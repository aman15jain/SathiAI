import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/router/app_router.dart';
import '../../../core/router/router_state.dart';
import '../../../core/theme/care_tokens.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/domain/app_user.dart';
import 'assistant_widgets.dart';
import 'voice_mic_button.dart';
import 'voice_screen.dart';

/// The small SathiAI icon in the lower right corner of every section. Tapping it opens the
/// assistant in a pop-up over the current screen; dragging it up or down moves it out of the way.
///
/// It is hidden where it would get in the way: while signed out, in the assistant itself, during a
/// call, on the SOS screen, in a running game, and while the keyboard or a dialog is open.
class AssistantBubbleOverlay extends ConsumerStatefulWidget {
  const AssistantBubbleOverlay({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<AssistantBubbleOverlay> createState() => _AssistantBubbleOverlayState();
}

class _AssistantBubbleOverlayState extends ConsumerState<AssistantBubbleOverlay> {
  static const _size = 56.0;
  static const _hiddenOn = {'', '/splash', '/voice', '/assistant', '/connect/call', '/emergency'};
  static const _tabs = {
    '/home', '/medicines', '/family', '/profile', //
    '/caregiver', '/caregiver/family', '/caregiver/alerts', '/caregiver/notifications', '/caregiver/profile',
  };
  static const _withAddButton = {'/medicines', '/family', '/caregiver/family', '/emergency/contacts', '/care-providers'};

  /// How far the user dragged it up from its usual place.
  double _raised = 0;

  bool _show(String path) => !_hiddenOn.contains(path) && !path.startsWith('/games/');

  /// Clear of the tab bar, an add button, or a message or booking bar at the bottom.
  double _bottom(String path, {required bool elder}) {
    final clear =
        CareSpacing.lg +
        (_tabs.contains(path) ? 80 : 0) +
        (_withAddButton.contains(path) || path.startsWith('/care-providers/') ? 80 : 0) +
        (path.startsWith('/connect/chat/') || path.startsWith('/find-caregivers/') ? 96 : 0);
    // Elders also have the small mic (VoiceMicOverlay) in this corner: sit just above it.
    return elder && voiceMicVisibleOn(path) ? math.max(clear, voiceMicBottomOffset(path) + 64) : clear;
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(appRouterProvider);
    final popups = ref.watch(openPopupsProvider);
    final auth = ref.watch(authControllerProvider);
    final elder = auth is AuthAuthenticated && auth.user.role == AppRole.elder;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (auth is AuthAuthenticated)
          _AfterFrame(
            listenable: Listenable.merge([router.routerDelegate, popups]),
            builder: (context) {
              final path = currentPathOf(router);
              final media = MediaQuery.of(context);
              if (!_show(path) || popups.any || media.viewInsets.bottom > 0) return const SizedBox.shrink();
              final base = _bottom(path, elder: elder) + media.viewPadding.bottom;
              final highest = (media.size.height - media.viewPadding.top - kToolbarHeight - _size).clamp(base, double.infinity);
              return Align(
                alignment: Alignment.bottomRight,
                child: Padding(
                  padding: EdgeInsets.only(right: CareSpacing.lg, bottom: (base + _raised).clamp(base, highest)),
                  child: GestureDetector(
                    onVerticalDragUpdate: (d) => setState(() => _raised = (_raised - d.delta.dy).clamp(0, highest - base)),
                    child: Semantics(
                      button: true,
                      label: AppStrings.of(context).assistantOpen,
                      child: Container(
                        key: const Key('assistant-bubble'),
                        width: _size,
                        height: _size,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: assistantGradient,
                          boxShadow: [BoxShadow(color: Color(0x40106B52), blurRadius: 14, offset: Offset(0, 5))],
                        ),
                        child: Material(
                          type: MaterialType.transparency,
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: () => unawaited(router.push('/assistant')),
                            child: const Center(child: SathiRobot(size: 46)),
                          ),
                        ),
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

/// Rebuilds when [listenable] changes, after the current frame: routes can change mid-build.
class _AfterFrame extends StatefulWidget {
  const _AfterFrame({required this.listenable, required this.builder});
  final Listenable listenable;
  final WidgetBuilder builder;

  @override
  State<_AfterFrame> createState() => _AfterFrameState();
}

class _AfterFrameState extends State<_AfterFrame> {
  late final Listenable _listenable = widget.listenable;

  @override
  void initState() {
    super.initState();
    _listenable.addListener(_changed);
  }

  @override
  void dispose() {
    _listenable.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (mounted) setState(() {});
      })
      ..ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// The same assistant as the full screen, in a panel over whatever the user was looking at.
Page<void> assistantPopupPage(GoRouterState state) => CustomTransitionPage<void>(
  key: state.pageKey,
  opaque: false,
  barrierDismissible: true,
  barrierColor: const Color(0x660B1F2A),
  barrierLabel: 'SathiAI',
  transitionDuration: const Duration(milliseconds: 220),
  transitionsBuilder: (context, animation, _, child) => FadeTransition(
    opacity: animation,
    child: ScaleTransition(
      alignment: Alignment.bottomRight,
      scale: Tween(begin: 0.85, end: 1.0).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
      child: child,
    ),
  ),
  child: const _AssistantPopup(),
);

class _AssistantPopup extends StatelessWidget {
  const _AssistantPopup();

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final available = media.size.height - media.padding.top - CareSpacing.md * 2;
    // While typing, use all the height there is.
    final height = media.viewInsets.bottom > 0 ? available : (available * 0.88).clamp(0.0, 760.0);
    return Align(
      alignment: Alignment.bottomRight,
      child: Padding(
        padding: const EdgeInsets.all(CareSpacing.md),
        child: SizedBox(
          width: (media.size.width - CareSpacing.md * 2).clamp(0.0, 430.0),
          height: height,
          child: ClipRRect(
            key: const Key('assistant-popup'),
            borderRadius: BorderRadius.circular(28),
            child: MediaQuery.removePadding(context: context, removeTop: true, child: const VoiceScreen(popup: true)),
          ),
        ),
      ),
    );
  }
}
