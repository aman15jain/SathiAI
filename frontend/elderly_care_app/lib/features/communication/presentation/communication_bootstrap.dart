import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/router/app_router.dart';
import '../../auth/application/auth_controller.dart';
import '../../notifications/data/push_service.dart';
import '../application/call_controller.dart';
import '../application/communication_providers.dart';
import '../data/communication_repository.dart';
import '../data/realtime_service.dart';
import '../domain/communication_models.dart';
import 'chat_widgets.dart';

/// Sits above every screen. While someone is logged in it keeps the live connection open,
/// and when a call starts ringing (either way) it opens the call screen, wherever the user
/// is in the app, and it shows a banner for a new message unless that chat is already open.
/// On logout it hangs up and disconnects.
class CommunicationBootstrap extends ConsumerStatefulWidget {
  const CommunicationBootstrap({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<CommunicationBootstrap> createState() =>
      _CommunicationBootstrapState();
}

class _CommunicationBootstrapState
    extends ConsumerState<CommunicationBootstrap> {
  StreamSubscription<RealtimeEvent>? _messages;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _syncConnection(ref.read(authControllerProvider)),
    );
    _messages = ref
        .read(realtimeServiceProvider)
        .events
        .where((e) => e.name == 'message:new')
        .listen(_onMessage);
  }

  @override
  void dispose() {
    _messages?.cancel();
    super.dispose();
  }

  Future<void> _onMessage(RealtimeEvent e) async {
    final auth = ref.read(authControllerProvider);
    if (!mounted || auth is! AuthAuthenticated) return;
    final ChatMessage m;
    try {
      m = ChatMessage.fromJson(e.data);
    } catch (_) {
      return;
    }
    if (m.senderId == auth.user.id) return;
    final router = ref.read(appRouterProvider);
    final here = router.routerDelegate.currentConfiguration.uri.path;
    // The Messages screen and that conversation show it already; never cover a call.
    if (here.startsWith('/connect')) return;
    var contacts = ref.read(chatContactsProvider).value;
    if (contacts == null) {
      try {
        contacts = await ref.read(communicationRepositoryProvider).contacts();
      } catch (_) {
        contacts = const <ChatContact>[];
      }
      if (!mounted) return;
    }
    final name = contacts.where((c) => c.userId == m.senderId).firstOrNull?.name;
    final s = AppStrings.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 6),
        content: Text(
          '${name == null ? s.chat : s.newMessageFrom(name)}: ${previewText(s, m.kind, m.body)}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        action: SnackBarAction(
          label: s.openAttachment,
          onPressed: () => router.push('/connect/chat/${m.senderId}', extra: name),
        ),
      ),
    );
  }

  void _syncConnection(AuthState auth) {
    final rt = ref.read(realtimeServiceProvider);
    if (auth is AuthAuthenticated) {
      rt.connect();
      // Best effort and idempotent: init() only runs once; register() re-sends the token each login.
      final push = ref.read(pushServiceProvider);
      unawaited(push.init().then((_) => push.register()));
    } else if (auth is AuthUnauthenticated) {
      final call = ref.read(callControllerProvider);
      if (call.inCall) ref.read(callControllerProvider.notifier).hangUp();
      rt.disconnect();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AuthState>(authControllerProvider, (prev, next) {
      final changedUser =
          prev is AuthAuthenticated &&
          next is AuthAuthenticated &&
          prev.user.id != next.user.id;
      if (changedUser) ref.read(realtimeServiceProvider).disconnect();
      _syncConnection(next);
    });
    final signedIn = ref.watch(authControllerProvider) is AuthAuthenticated;
    if (signedIn) ref.watch(communicationLiveUpdatesProvider);

    ref.listen<CallState>(callControllerProvider, (prev, next) {
      final opened =
          (next.phase == CallPhase.incoming ||
              next.phase == CallPhase.outgoing) &&
          !(prev?.inCall ?? false);
      if (!opened) return;
      final router = ref.read(appRouterProvider);
      final here = router.routerDelegate.currentConfiguration.uri.path;
      if (here != '/connect/call') router.push('/connect/call');
    });
    return widget.child;
  }
}
