import 'dart:async';

import 'package:dio/dio.dart';
import 'package:elderly_care_app/features/communication/data/call_media_engine.dart';
import 'package:elderly_care_app/features/communication/data/chat_media.dart';
import 'package:elderly_care_app/features/communication/data/communication_repository.dart';
import 'package:elderly_care_app/features/communication/data/realtime_service.dart';
import 'package:elderly_care_app/features/communication/domain/communication_models.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// An in-memory stand-in for the Socket.IO gateway: records what the app sends, replies
/// with scripted acks, and lets a test push server events.
class FakeRealtimeService implements RealtimeService {
  final _status = ValueNotifier(RealtimeStatus.disconnected);
  final _events = StreamController<RealtimeEvent>.broadcast();
  final List<({String event, Map<String, dynamic> payload})> sent = [];

  /// Ack per event name; default `{ok: true}`.
  final Map<String, Map<String, dynamic> Function(Map<String, dynamic> payload)> acks = {};
  int connectCount = 0;
  int disconnectCount = 0;

  @override
  ValueListenable<RealtimeStatus> get status => _status;

  @override
  Stream<RealtimeEvent> get events => _events.stream;

  @override
  Future<void> connect() async {
    connectCount++;
    _status.value = RealtimeStatus.connected;
  }

  @override
  void disconnect() {
    disconnectCount++;
    _status.value = RealtimeStatus.disconnected;
  }

  @override
  Future<Map<String, dynamic>> request(String event, Map<String, dynamic> payload, {Duration timeout = const Duration(seconds: 10)}) async {
    sent.add((event: event, payload: payload));
    return acks[event]?.call(payload) ?? {'ok': true};
  }

  /// Delivers a server event to the app.
  void push(String name, Map<String, dynamic> data) => _events.add(RealtimeEvent(name, data));

  List<String> get sentEvents => [for (final s in sent) s.event];
}

class FakeCommunicationRepository extends CommunicationRepository {
  FakeCommunicationRepository() : super(Dio());

  List<ChatContact> contactsToReturn = [];
  List<CallHistoryEntry> callsToReturn = [];
  final Map<String, List<ChatMessage>> messagesByUser = {};
  final List<({String to, String body})> sentOverHttp = [];
  int markReadCount = 0;

  @override
  Future<List<ChatContact>> contacts() async => contactsToReturn;

  @override
  Future<UnreadCounts> unread() async {
    final byUser = {for (final c in contactsToReturn) if (c.unread > 0) c.userId: c.unread};
    return UnreadCounts(total: byUser.values.fold(0, (a, b) => a + b), byUser: byUser);
  }

  final List<({String userId, DateTime? before, int limit})> pageRequests = [];

  /// Oldest first, like the server; [before]/[limit] page backwards through history.
  @override
  Future<List<ChatMessage>> messages(String userId, {DateTime? before, int limit = 50}) async {
    pageRequests.add((userId: userId, before: before, limit: limit));
    final all = [...(messagesByUser[userId] ?? const <ChatMessage>[])]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final older = before == null ? all : all.where((m) => m.createdAt.isBefore(before)).toList();
    return older.length <= limit ? older : older.sublist(older.length - limit);
  }

  final List<({String to, MessageKind kind, int bytes, String? fileName, int? durationMs, String? caption})> attachmentsSent = [];

  /// Set to make the next upload fail the way the server refuses a file.
  Object? attachmentError;

  @override
  Future<ChatMessage> sendAttachment({
    required String recipientId,
    required MessageKind kind,
    required Uint8List bytes,
    String? fileName,
    int? durationMs,
    String? caption,
  }) async {
    if (attachmentError != null) throw attachmentError!;
    attachmentsSent.add((to: recipientId, kind: kind, bytes: bytes.length, fileName: fileName, durationMs: durationMs, caption: caption));
    final id = 'att-${attachmentsSent.length}';
    return ChatMessage(
      id: 'msg-$id',
      senderId: 'u1',
      recipientId: recipientId,
      body: caption ?? '',
      createdAt: DateTime.now(),
      deliveredAt: DateTime.now(),
      kind: kind,
      attachment: MessageAttachment(
        id: id,
        mimeType: switch (kind) {
          MessageKind.image => 'image/png',
          MessageKind.voice => 'audio/mp4',
          MessageKind.video => 'video/mp4',
          _ => 'application/pdf',
        },
        fileName: fileName ?? 'file',
        sizeBytes: bytes.length,
        durationMs: durationMs,
        url: '/api/communication/attachments/$id/content?u=u1&exp=1&sig=x',
      ),
    );
  }

  CardOptions cardOptionsToReturn = const CardOptions();
  final Map<String, ResolvedCard> cards = {};
  final List<({String to, CardType type, String? refId})> cardsSent = [];

  @override
  Future<CardOptions> cardOptions(String userId) async => cardOptionsToReturn;

  @override
  Future<ResolvedCard> card(String messageId) async => cards[messageId] ?? const ResolvedCard(type: CardType.medicationReminder, unavailable: CardUnavailable.notFound);

  @override
  Future<ChatMessage> sendCard({required String recipientId, required CardType type, String? refId}) async {
    cardsSent.add((to: recipientId, type: type, refId: refId));
    final id = 'card-${cardsSent.length}';
    return ChatMessage(
      id: id,
      senderId: 'u1',
      recipientId: recipientId,
      body: 'card',
      createdAt: DateTime.now(),
      kind: MessageKind.card,
      card: MessageCardRef(type: type, refId: refId ?? recipientId),
    );
  }

  SearchResults searchToReturn = const SearchResults();
  final List<String> searches = [];

  @override
  Future<SearchResults> search(String query) async {
    searches.add(query);
    return searchToReturn;
  }

  @override
  Future<Uint8List?> contactPhoto(String userId) async => null;

  @override
  Future<ChatMessage> send(String recipientId, String body) async {
    sentOverHttp.add((to: recipientId, body: body));
    return ChatMessage(id: 'http-${sentOverHttp.length}', senderId: 'me', recipientId: recipientId, body: body, createdAt: DateTime.now());
  }

  @override
  Future<void> markRead(String userId) async => markReadCount++;

  @override
  Future<List<CallHistoryEntry>> calls() async => callsToReturn;

  /// What the server's iceTransportPolicy says (WEBRTC_FORCE_RELAY).
  bool relayOnly = false;

  @override
  Future<({List<Map<String, dynamic>> servers, bool relayOnly})> iceConfig() async => (servers: await iceServers(), relayOnly: relayOnly);

  @override
  Future<List<Map<String, dynamic>>> iceServers() async => [
    {
      'urls': ['stun:stun.example.org:3478'],
    },
  ];
}

/// Pretends to be WebRTC: records offers/answers and lets the test say when media connects.
class FakeCallMediaEngine implements CallMediaEngine {
  FakeCallMediaEngine({this.denyPermission = false});
  final bool denyPermission;
  bool opened = false;
  bool closed = false;
  bool? video;
  bool relayOnly = false;
  bool micOn = true;
  bool cameraOn = true;
  bool speakerOn = false;
  int cameraSwitches = 0;
  final List<Map<String, dynamic>> appliedIce = [];
  Map<String, dynamic>? remoteOffer;
  Map<String, dynamic>? remoteAnswer;
  void Function(MediaConnection)? _onConnection;

  /// Simulates WebRTC reporting the connection state.
  void reportConnection(MediaConnection c) => _onConnection?.call(c);

  @override
  Future<void> open({
    required bool video,
    required List<Map<String, dynamic>> iceServers,
    bool relayOnly = false,
    required void Function(Map<String, dynamic> candidate) onIceCandidate,
    required void Function(MediaConnection state) onConnection,
    required VoidCallback onRemoteMedia,
  }) async {
    if (denyPermission) throw MediaAccessException(video);
    this.video = video;
    this.relayOnly = relayOnly;
    opened = true;
    _onConnection = onConnection;
  }

  @override
  Future<Map<String, dynamic>> createOffer({bool iceRestart = false}) async => {'type': 'offer', 'sdp': iceRestart ? 'restart' : 'fake-offer'};

  @override
  Future<Map<String, dynamic>> acceptOffer(Map<String, dynamic> offer) async {
    remoteOffer = offer;
    return {'type': 'answer', 'sdp': 'fake-answer'};
  }

  @override
  Future<void> acceptAnswer(Map<String, dynamic> answer) async => remoteAnswer = answer;

  @override
  Future<void> addIceCandidate(Map<String, dynamic> candidate) async => appliedIce.add(candidate);

  @override
  Future<void> setMicEnabled(bool on) async => micOn = on;

  @override
  Future<void> setCameraEnabled(bool on) async => cameraOn = on;

  @override
  Future<void> switchCamera() async => cameraSwitches++;

  @override
  Future<void> setSpeakerOn(bool on) async => speakerOn = on;

  @override
  bool get hasLocalVideo => video ?? false;

  @override
  bool get hasRemoteVideo => false;

  @override
  Widget localView() => const SizedBox.shrink();

  @override
  Widget remoteView() => const SizedBox.shrink();

  @override
  Future<void> close() async => closed = true;
}

/// Hands out fake engines and remembers them so a test can drive the last one.
class FakeCallMediaEngines {
  final List<FakeCallMediaEngine> created = [];
  bool denyPermission = false;
  FakeCallMediaEngine get last => created.last;

  CallMediaEngine create() {
    final e = FakeCallMediaEngine(denyPermission: denyPermission);
    created.add(e);
    return e;
  }
}

/// Returns scripted picks instead of opening the system pickers.
class FakeChatMediaPicker extends ChatMediaPicker {
  PickedMedia? photo;
  PickedMedia? video;
  PickedMedia? file;
  bool camera = false;

  @override
  bool get supportsCamera => camera;

  @override
  Future<PickedMedia?> pickPhoto({bool camera = false}) async => photo;

  @override
  Future<PickedMedia?> pickVideo({bool camera = false}) async => video;

  @override
  Future<PickedMedia?> pickFile() async => file;
}

/// Pretends to record: [start] succeeds unless [denied]; [stop] returns [result].
class FakeVoiceNoteRecorder extends VoiceNoteRecorder {
  bool denied = false;
  bool recording = false;
  int cancels = 0;
  RecordedVoice? result = RecordedVoice(
    bytes: Uint8List.fromList([0, 0, 0, 0x18, ...'ftypM4A '.codeUnits, ...List.filled(32, 0)]),
    fileName: 'voice.m4a',
    duration: const Duration(seconds: 3),
  );

  @override
  Future<bool> start() async {
    if (denied) return false;
    recording = true;
    return true;
  }

  @override
  Future<RecordedVoice?> stop() async {
    recording = false;
    return result;
  }

  @override
  Future<void> cancel() async {
    recording = false;
    cancels++;
  }

  @override
  Future<void> dispose() async {}
}
