import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/application/auth_controller.dart';
import '../domain/voice_models.dart';

/// One bubble in the assistant conversation.
class AssistantTurn {
  const AssistantTurn.user(String this.text) : reply = null, note = false;
  const AssistantTurn.assistant(AssistantReply this.reply) : text = null, note = false;

  /// Something that went wrong while running an action ("Could not open the phone app.").
  const AssistantTurn.note(String this.text) : reply = null, note = true;

  final String? text;
  final AssistantReply? reply;
  final bool note;
  bool get fromUser => reply == null && !note;
}

class AssistantConversation {
  const AssistantConversation({this.turns = const [], this.sessionId});
  final List<AssistantTurn> turns;
  final String? sessionId;
}

/// The conversation so far, kept in memory while the app is open so it is still there after the
/// assistant opened another screen. Cleared when a different account signs in (or on sign-out).
class AssistantConversationController extends Notifier<AssistantConversation> {
  static const _maxTurns = 100;

  @override
  AssistantConversation build() {
    ref.watch(authControllerProvider.select((a) => a is AuthAuthenticated ? a.user.id : null));
    return const AssistantConversation();
  }

  void add(AssistantTurn turn) {
    final turns = [...state.turns, turn];
    state = AssistantConversation(
      turns: turns.length > _maxTurns ? turns.sublist(turns.length - _maxTurns) : turns,
      sessionId: turn.reply?.sessionId ?? state.sessionId,
    );
  }

  void clear() => state = const AssistantConversation();
}

final assistantConversationProvider = NotifierProvider<AssistantConversationController, AssistantConversation>(AssistantConversationController.new);
