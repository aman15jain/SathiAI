import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_failure.dart';
import '../../auth/application/auth_controller.dart';
import '../data/communication_repository.dart';
import '../data/realtime_service.dart';
import '../domain/communication_models.dart';

/// Family members the user can call or message (ACCEPTED links only, decided by the server).
final chatContactsProvider = FutureProvider.autoDispose<List<ChatContact>>(
  (ref) => ref.watch(communicationRepositoryProvider).contacts(),
);

final unreadMessagesProvider = FutureProvider.autoDispose<UnreadCounts>(
  (ref) => ref.watch(communicationRepositoryProvider).unread(),
);

final callHistoryProvider = FutureProvider.autoDispose<List<CallHistoryEntry>>(
  (ref) => ref.watch(communicationRepositoryProvider).calls(),
);

/// A contact's profile photo. Keyed by when it last changed, so a new photo is fetched once
/// and an unchanged one is never downloaded again.
final contactPhotoProvider = FutureProvider.autoDispose
    .family<Uint8List?, ({String userId, DateTime version})>((ref, key) {
      ref.keepAlive();
      return ref.watch(communicationRepositoryProvider).contactPhoto(key.userId);
    });

/// People and messages matching a search (at least two characters, decided by the server).
final messageSearchProvider = FutureProvider.autoDispose
    .family<SearchResults, String>((ref, query) async {
      final q = query.trim();
      if (q.length < 2) return const SearchResults();
      return ref.watch(communicationRepositoryProvider).search(q);
    });

/// A smart card's live content, by message id.
final messageCardProvider = FutureProvider.autoDispose
    .family<ResolvedCard, String>(
      (ref, messageId) =>
          ref.watch(communicationRepositoryProvider).card(messageId),
    );

/// What can be shared as a card in the conversation with this user.
final cardOptionsProvider = FutureProvider.autoDispose
    .family<CardOptions, String>(
      (ref, userId) =>
          ref.watch(communicationRepositoryProvider).cardOptions(userId),
    );

/// Whether the other person is typing in this conversation right now.
class PeerTyping extends Notifier<bool> {
  PeerTyping(this.peerId);
  final String peerId;
  Timer? _clear;

  @override
  bool build() {
    final sub = ref.watch(realtimeServiceProvider).events.listen((e) {
      if (e.name == 'typing' && e.data['userId'] == peerId) {
        _set(e.data['typing'] == true);
      } else if (e.name == 'message:new' && e.data['senderId'] == peerId) {
        _set(false);
      }
    });
    ref.onDispose(() {
      sub.cancel();
      _clear?.cancel();
    });
    return false;
  }

  void _set(bool typing) {
    _clear?.cancel();
    state = typing;
    // A "stopped" event can be lost (app closed): never show typing for long.
    if (typing) _clear = Timer(const Duration(seconds: 6), () => state = false);
  }
}

final peerTypingProvider = NotifierProvider.autoDispose
    .family<PeerTyping, bool, String>(PeerTyping.new);

/// Keeps the contact list, unread badge and call history fresh from live events. Kept alive
/// by CommunicationBootstrap while someone is logged in.
final communicationLiveUpdatesProvider = Provider<void>((ref) {
  final sub = ref.watch(realtimeServiceProvider).events.listen((e) {
    switch (e.name) {
      case 'message:new' || 'message:read' || 'presence':
        ref.invalidate(unreadMessagesProvider);
        ref.invalidate(chatContactsProvider);
      case 'call:missed' || 'call:ended':
        ref.invalidate(callHistoryProvider);
    }
  });
  ref.onDispose(sub.cancel);
});

/// One conversation, newest at the end. Sends over the live socket when connected and
/// falls back to plain HTTP otherwise; shows sent / delivered / read ticks.
class ChatController extends AsyncNotifier<List<ChatMessage>> {
  ChatController(this.peerId);
  final String peerId;
  StreamSubscription<RealtimeEvent>? _sub;
  int _localIds = 0;
  static const _pageSize = 50;
  bool _hasMoreOlder = false;
  bool _loadingOlder = false;
  DateTime? _typingSentAt;
  Timer? _typingStop;

  /// Whether the server may have messages older than the first one shown.
  bool get hasMoreOlder => _hasMoreOlder;
  bool get loadingOlder => _loadingOlder;

  CommunicationRepository get _repo =>
      ref.read(communicationRepositoryProvider);
  RealtimeService get _rt => ref.read(realtimeServiceProvider);

  String? get myId => switch (ref.read(authControllerProvider)) {
    AuthAuthenticated(user: final u) => u.id,
    _ => null,
  };

  @override
  Future<List<ChatMessage>> build() async {
    _sub?.cancel();
    _sub = _rt.events.listen(_onEvent);
    ref.onDispose(() {
      _sub?.cancel();
      _typingStop?.cancel();
    });
    final messages = await _repo.messages(peerId, limit: _pageSize);
    _hasMoreOlder = messages.length >= _pageSize;
    unawaited(markRead());
    return messages;
  }

  /// Prepends the page of messages before the first one shown.
  Future<void> loadOlder() async {
    final list = state.value;
    if (list == null || list.isEmpty || _loadingOlder || !_hasMoreOlder) return;
    _loadingOlder = true;
    state = AsyncData(list);
    try {
      final firstSaved = list.firstWhere((m) => !m.pending, orElse: () => list.first);
      final older = await _repo.messages(
        peerId,
        before: firstSaved.createdAt,
        limit: _pageSize,
      );
      _hasMoreOlder = older.length >= _pageSize;
      final current = state.value ?? list;
      final known = {for (final m in current) m.id};
      state = AsyncData([
        ...older.where((m) => !known.contains(m.id)),
        ...current,
      ]);
    } finally {
      _loadingOlder = false;
      final current = state.value;
      if (current != null) state = AsyncData(current);
    }
  }

  /// Tells the other person we're typing: at most every 3 seconds, and "stopped" after a
  /// pause. Purely cosmetic, so failures are ignored.
  void typing() {
    final now = DateTime.now();
    if (_typingSentAt == null ||
        now.difference(_typingSentAt!) > const Duration(seconds: 3)) {
      _typingSentAt = now;
      unawaited(_sendTyping(true));
    }
    _typingStop?.cancel();
    _typingStop = Timer(const Duration(seconds: 4), stoppedTyping);
  }

  void stoppedTyping() {
    _typingStop?.cancel();
    if (_typingSentAt == null) return;
    _typingSentAt = null;
    unawaited(_sendTyping(false));
  }

  Future<void> _sendTyping(bool typing) async {
    try {
      await _rt.request('typing', {'userId': peerId, 'typing': typing});
    } catch (_) {}
  }

  Future<void> markRead() async {
    try {
      final ack = await _rt.request('message:read', {'userId': peerId});
      if (ack['ok'] != true) await _repo.markRead(peerId);
      ref.invalidate(unreadMessagesProvider);
    } catch (_) {}
  }

  /// Returns null on success, otherwise a message to show.
  Future<String?> send(String text) async {
    final body = text.trim();
    final me = myId;
    if (body.isEmpty || me == null) return null;
    stoppedTyping();
    final temp = ChatMessage(
      id: 'local-${_localIds++}',
      senderId: me,
      recipientId: peerId,
      body: body,
      createdAt: DateTime.now(),
      pending: true,
    );
    _put(temp);
    try {
      ChatMessage sent;
      final ack = await _rt.request('message:send', {
        'recipientId': peerId,
        'body': body,
      });
      if (ack['ok'] == true) {
        sent = ChatMessage.fromJson(ack['message'] as Map<String, dynamic>);
      } else if (ack['status'] == 503 || ack['status'] == 504) {
        sent = await _repo.send(peerId, body);
      } else {
        throw StateError((ack['error'] as String?) ?? 'not sent');
      }
      _replace(temp.id, sent);
      return null;
    } catch (_) {
      _replace(temp.id, temp.copyWith(failed: true));
      return 'The message could not be sent. Please try again.';
    }
  }

  /// Uploads a photo, video, voice note or file. Shown at once as "Sending…"; returns null on
  /// success, otherwise the reason it wasn't sent (the server explains refused files).
  Future<String?> sendAttachment({
    required MessageKind kind,
    required Uint8List bytes,
    required String fileName,
    int? durationMs,
    String? caption,
  }) async {
    final me = myId;
    if (me == null) return null;
    final temp = ChatMessage(
      id: 'local-${_localIds++}',
      senderId: me,
      recipientId: peerId,
      body: caption?.trim() ?? '',
      createdAt: DateTime.now(),
      pending: true,
      kind: kind,
    );
    _put(temp);
    try {
      final sent = await _repo.sendAttachment(
        recipientId: peerId,
        kind: kind,
        bytes: bytes,
        fileName: fileName,
        durationMs: durationMs,
        caption: caption,
      );
      _replace(temp.id, sent);
      return null;
    } catch (e) {
      _replace(temp.id, temp.copyWith(failed: true));
      return _problem(e);
    }
  }

  /// Shares a smart card (a dose, a safety concern or today's health).
  Future<String?> sendCard(CardType type, {String? refId}) async {
    try {
      final sent = await _repo.sendCard(
        recipientId: peerId,
        type: type,
        refId: refId,
      );
      _replace(sent.id, sent);
      return null;
    } catch (e) {
      return _problem(e);
    }
  }

  /// The server's own explanation of a refused request (it is written for the user).
  static String _problem(Object e) => AppFailure.fromError(e).message;

  void _put(ChatMessage m) {
    final list = [...(state.value ?? const <ChatMessage>[])];
    if (list.any((x) => x.id == m.id)) return;
    list.add(m);
    state = AsyncData(list);
  }

  void _replace(String id, ChatMessage m) {
    final list = [...(state.value ?? const <ChatMessage>[])];
    // The live echo of our own message may already have arrived.
    list.removeWhere((x) => x.id == m.id && x.id != id);
    final i = list.indexWhere((x) => x.id == id);
    if (i >= 0) {
      list[i] = m;
    } else {
      list.add(m);
    }
    state = AsyncData(list);
  }

  void _onEvent(RealtimeEvent e) {
    final me = myId;
    if (state.value == null || me == null) return;
    switch (e.name) {
      case 'message:new':
        final m = ChatMessage.fromJson(e.data);
        final theirs = m.senderId == peerId && m.recipientId == me;
        final mine = m.senderId == me && m.recipientId == peerId;
        if (!theirs && !mine) return;
        final list = [...state.value!];
        final pendingMatch = mine
            ? list.indexWhere(
                (x) => x.pending && x.kind == m.kind && x.body == m.body,
              )
            : -1;
        if (list.any((x) => x.id == m.id)) return;
        if (pendingMatch >= 0) {
          list[pendingMatch] = m;
        } else {
          list.add(m);
        }
        state = AsyncData(list);
        if (theirs) unawaited(markRead());
      case 'message:read':
        if (e.data['by'] != peerId) return;
        final at =
            DateTime.tryParse((e.data['readAt'] as String?) ?? '')?.toLocal() ??
            DateTime.now();
        state = AsyncData([
          for (final m in state.value!)
            m.senderId == me && m.readAt == null && !m.pending
                ? m.copyWith(readAt: at, deliveredAt: m.deliveredAt ?? at)
                : m,
        ]);
    }
  }
}

final chatControllerProvider = AsyncNotifierProvider.autoDispose
    .family<ChatController, List<ChatMessage>, String>(ChatController.new);
