import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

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

/// Keeps the contact list, unread badge and call history fresh from live events. Kept alive
/// by CommunicationBootstrap while someone is logged in.
final communicationLiveUpdatesProvider = Provider<void>((ref) {
  final sub = ref.watch(realtimeServiceProvider).events.listen((e) {
    switch (e.name) {
      case 'message:new' || 'message:read':
        ref.invalidate(unreadMessagesProvider);
        ref.invalidate(chatContactsProvider);
      case 'presence':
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
    ref.onDispose(() => _sub?.cancel());
    final messages = await _repo.messages(peerId);
    unawaited(markRead());
    return messages;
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
            ? list.indexWhere((x) => x.pending && x.body == m.body)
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
