import 'dart:async';

import 'package:dio/dio.dart';
import 'package:elderly_care_app/features/communication/data/call_media_engine.dart';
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

  @override
  Future<List<ChatMessage>> messages(String userId) async => [...(messagesByUser[userId] ?? const [])];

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
