import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/router/app_router.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/domain/app_user.dart';

/// Pages where a floating mic would be in the way or pointless: the home screen (it has the big
/// Talk card), the voice screen itself, calls and chats (the chat's own record button sits in the same corner),
/// the SOS flow, and everything before sign-in.
const _hiddenPrefixes = ['/home', '/voice', '/assistant', '/connect/call', '/connect/chat', '/emergency', '/splash', '/login', '/register', '/role-selection', '/welcome'];

/// The elder's four tab roots have a bottom navigation bar, so the mic floats above it there.
const _tabRoots = {'/home', '/medicines', '/family', '/profile'};

bool voiceMicVisibleOn(String path) => !_hiddenPrefixes.any((p) => path == p || path.startsWith('$p/'));

double voiceMicBottomOffset(String path) => _tabRoots.contains(path) ? 96 : 20;

/// Not used: the SathiAI icon (AssistantBubbleOverlay) is the only floating button now.
///
/// A small mic pinned to the bottom-right of every elder page, so the elder can say where to go
/// (or ask something) without walking back to the home screen first. It opens the same voice
/// screen as the home "Talk" card; nothing listens in the background.
class VoiceMicOverlay extends ConsumerWidget {
  const VoiceMicOverlay({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    final isElder = auth is AuthAuthenticated && auth.user.role == AppRole.elder;
    if (!isElder) return child;

    final router = ref.watch(appRouterProvider);
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Stack(
      children: [
        child,
        // Rebuilds on every navigation so the button follows the current page.
        ListenableBuilder(
          listenable: router.routerDelegate,
          builder: (context, _) {
            final path = router.routerDelegate.currentConfiguration.last.matchedLocation;
            if (keyboardOpen || !voiceMicVisibleOn(path)) return const SizedBox.shrink();
            final s = AppStrings.of(context);
            return Positioned(
              right: 16,
              bottom: voiceMicBottomOffset(path) + MediaQuery.paddingOf(context).bottom,
              child: Semantics(
                button: true,
                label: s.talkToSathi,
                child: Material(
                  key: const Key('voice-mic-overlay'),
                  color: Theme.of(context).colorScheme.primary,
                  shape: const CircleBorder(),
                  elevation: 4,
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => router.push('/voice'),
                    child: SizedBox.square(
                      dimension: 52,
                      child: Icon(Icons.mic, color: Theme.of(context).colorScheme.onPrimary),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
