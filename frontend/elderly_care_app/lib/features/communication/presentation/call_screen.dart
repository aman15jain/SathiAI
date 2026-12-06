import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/care_tokens.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/domain/app_user.dart';
import '../application/call_controller.dart';
import '../domain/communication_models.dart';

/// Incoming, ringing and active call screen. Shows "Connecting…" until WebRTC reports that
/// audio/video is actually flowing — it never pretends a call is connected.
class CallScreen extends ConsumerStatefulWidget {
  const CallScreen({super.key});

  @override
  ConsumerState<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends ConsumerState<CallScreen> {
  Timer? _ticker;
  Timer? _closeTimer;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && ref.read(callControllerProvider).phase == CallPhase.active) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _closeTimer?.cancel();
    super.dispose();
  }

  void _leave() {
    ref.read(callControllerProvider.notifier).dismiss();
    if (context.canPop()) {
      context.pop();
    } else {
      final auth = ref.read(authControllerProvider);
      context.go(
        auth is AuthAuthenticated && auth.user.role == AppRole.caregiver
            ? '/caregiver'
            : '/home',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final call = ref.watch(callControllerProvider);
    final controller = ref.read(callControllerProvider.notifier);
    final engine = controller.engine;

    // Close the screen a few seconds after the call ends (the summary stays readable).
    ref.listen(callControllerProvider, (prev, next) {
      if (next.phase == CallPhase.ended && prev?.phase != CallPhase.ended) {
        _closeTimer?.cancel();
        _closeTimer = Timer(const Duration(seconds: 4), () {
          if (mounted &&
              ref.read(callControllerProvider).phase == CallPhase.ended) {
            _leave();
          }
        });
      }
    });

    final name = call.peerName ?? '';
    final status = switch (call.phase) {
      CallPhase.incoming =>
        call.isVideo ? s.incomingVideoCall : s.incomingVoiceCall,
      CallPhase.outgoing => s.calling,
      CallPhase.connecting => s.connectingCall,
      CallPhase.active =>
        call.reconnecting
            ? s.reconnecting
            : formatCallDuration(
                DateTime.now()
                    .difference(call.connectedAt ?? DateTime.now())
                    .inSeconds,
              ),
      CallPhase.ended => call.message ?? '',
      CallPhase.idle => '',
    };
    final showVideo =
        call.isVideo &&
        engine != null &&
        (call.phase == CallPhase.active ||
            call.phase == CallPhase.connecting ||
            call.phase == CallPhase.outgoing);

    return PopScope(
      canPop: !call.inCall,
      child: Scaffold(
        backgroundColor: CareColors.primaryDeepest,
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (showVideo && call.remoteMedia && engine.hasRemoteVideo)
              engine.remoteView(),
            if (showVideo && call.cameraOn && engine.hasLocalVideo)
              Positioned(
                right: 16,
                top: 48,
                width: 120,
                height: 160,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: engine.localView(),
                ),
              ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(CareSpacing.lg),
                child: Column(
                  children: [
                    const SizedBox(height: 32),
                    if (!(showVideo &&
                        call.remoteMedia &&
                        engine.hasRemoteVideo))
                      CircleAvatar(
                        radius: 56,
                        backgroundColor: CareColors.primarySoft,
                        child: Text(
                          name.isEmpty
                              ? '?'
                              : name.characters.first.toUpperCase(),
                          style: const TextStyle(
                            fontSize: 48,
                            fontWeight: FontWeight.w800,
                            color: CareColors.primaryDark,
                          ),
                        ),
                      ),
                    const SizedBox(height: CareSpacing.md),
                    Text(
                      name,
                      style: const TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: CareSpacing.sm),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        status,
                        style: const TextStyle(
                          fontSize: 20,
                          color: Colors.white70,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const Spacer(),
                    if (call.phase == CallPhase.incoming)
                      _IncomingButtons(
                        onAccept: controller.accept,
                        onDecline: controller.reject,
                      )
                    else if (call.inCall)
                      _ActiveControls(call: call, controller: controller)
                    else
                      SizedBox(
                        width: double.infinity,
                        height: 60,
                        child: FilledButton(
                          onPressed: _leave,
                          child: Text(
                            s.close,
                            style: const TextStyle(fontSize: 20),
                          ),
                        ),
                      ),
                    const SizedBox(height: CareSpacing.lg),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _IncomingButtons extends StatelessWidget {
  const _IncomingButtons({required this.onAccept, required this.onDecline});
  final VoidCallback onAccept;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _RoundButton(
          icon: Icons.call_end,
          label: s.decline,
          color: CareColors.danger,
          onPressed: onDecline,
        ),
        _RoundButton(
          icon: Icons.call,
          label: s.accept,
          color: CareColors.primary,
          onPressed: onAccept,
        ),
      ],
    );
  }
}

class _ActiveControls extends StatelessWidget {
  const _ActiveControls({required this.call, required this.controller});
  final CallState call;
  final CallController controller;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return Column(
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 18,
          runSpacing: 12,
          children: [
            _RoundButton(
              icon: call.micOn ? Icons.mic_none : Icons.mic_off,
              label: call.micOn ? s.mute : s.unmute,
              color: call.micOn ? Colors.white24 : Colors.white,
              iconColor: call.micOn ? Colors.white : CareColors.primaryDeepest,
              onPressed: controller.toggleMic,
            ),
            _RoundButton(
              icon: Icons.volume_up,
              label: s.speaker,
              color: call.speakerOn ? Colors.white : Colors.white24,
              iconColor: call.speakerOn
                  ? CareColors.primaryDeepest
                  : Colors.white,
              onPressed: controller.toggleSpeaker,
            ),
            if (call.isVideo) ...[
              _RoundButton(
                icon: call.cameraOn ? Icons.videocam : Icons.videocam_off,
                label: call.cameraOn ? s.cameraOff : s.cameraOn,
                color: call.cameraOn ? Colors.white24 : Colors.white,
                iconColor: call.cameraOn
                    ? Colors.white
                    : CareColors.primaryDeepest,
                onPressed: controller.toggleCamera,
              ),
              _RoundButton(
                icon: Icons.cameraswitch,
                label: s.switchCamera,
                color: Colors.white24,
                onPressed: controller.switchCamera,
              ),
            ],
          ],
        ),
        const SizedBox(height: CareSpacing.lg),
        _RoundButton(
          icon: Icons.call_end,
          label: s.endCall,
          color: CareColors.danger,
          size: 80,
          onPressed: controller.hangUp,
        ),
      ],
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onPressed,
    this.iconColor = Colors.white,
    this.size = 68,
  });
  final IconData icon;
  final String label;
  final Color color;
  final Color iconColor;
  final double size;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    // The label is part of the target too: a bigger, easier tap for elderly users.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onPressed,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: size,
            height: size,
            child: ElevatedButton(
              onPressed: onPressed,
              style: ElevatedButton.styleFrom(
                backgroundColor: color,
                foregroundColor: iconColor,
                shape: const CircleBorder(),
                padding: EdgeInsets.zero,
              ),
              child: Icon(icon, size: size * 0.45, semanticLabel: label),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            style: const TextStyle(color: Colors.white, fontSize: 15),
          ),
        ],
      ),
    );
  }
}
