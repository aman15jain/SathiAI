import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/care/care_connect_logo.dart';
import '../../../shared/widgets/care/care_states.dart';
import '../domain/voice_models.dart';

enum VoiceUiState { idle, listening, processing, speaking, error }

/// The gradient of the microphone and the send button.
const assistantGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [Color(0xFF3DBB7E), Color(0xFF14808A)],
);

/// Near-white page with soft mint hills at the bottom.
class AssistantBackground extends StatelessWidget {
  const AssistantBackground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(painter: const _HillsPainter(), child: child);
}

class _HillsPainter extends CustomPainter {
  const _HillsPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    canvas.drawRect(
      Offset.zero & size,
      Paint()..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFFF2FAF6), Colors.white, Color(0xFFF4FBF7)]).createShader(Offset.zero & size),
    );
    final back = Path()
      ..moveTo(0, h - 170)
      ..cubicTo(w * 0.25, h - 230, w * 0.45, h - 80, w * 0.7, h - 130)
      ..cubicTo(w * 0.85, h - 160, w * 0.95, h - 190, w, h - 200)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    final front = Path()
      ..moveTo(0, h - 90)
      ..cubicTo(w * 0.3, h - 30, w * 0.55, h - 130, w, h - 80)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(back, Paint()..color = CareColors.primarySoft.withValues(alpha: 0.55));
    canvas.drawPath(front, Paint()..color = CareColors.primaryTint.withValues(alpha: 0.4));
  }

  @override
  bool shouldRepaint(_HillsPainter oldDelegate) => false;
}

class AssistantHeader extends StatelessWidget {
  const AssistantHeader({super.key, required this.onBack, required this.onInfo, this.onStartOver, this.popup = false});
  final bool popup;
  final VoidCallback onBack;
  final VoidCallback onInfo;

  /// Null while there is nothing to clear.
  final VoidCallback? onStartOver;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(CareSpacing.lg, CareSpacing.sm, CareSpacing.lg, CareSpacing.sm),
      child: Row(
        children: [
          _RoundButton(
            icon: popup ? Icons.close : Icons.arrow_back,
            label: popup ? MaterialLocalizations.of(context).closeButtonTooltip : MaterialLocalizations.of(context).backButtonTooltip,
            onPressed: onBack,
          ),
          Expanded(
            child: Semantics(
              header: true,
              label: 'Sathi AI. ${s.assistantSubtitle}',
              excludeSemantics: true,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: CareSpacing.sm),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CareConnectMark(size: 40),
                      const SizedBox(width: CareSpacing.sm),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text.rich(
                            const TextSpan(
                              text: 'Sathi',
                              children: [
                                TextSpan(text: 'AI', style: TextStyle(color: Color(0xFF2FA36B))),
                              ],
                            ),
                            style: CareText.brandName.copyWith(fontSize: 26),
                          ),
                          Text(s.assistantSubtitle, style: CareText.tagline.copyWith(fontSize: 13)),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (onStartOver != null) ...[
            _RoundButton(icon: Icons.refresh, label: s.voiceNewChat, onPressed: onStartOver!),
            const SizedBox(width: CareSpacing.xs),
          ],
          _RoundButton(icon: Icons.info_outline, label: s.assistantInfoTitle, onPressed: onInfo),
        ],
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.label, required this.onPressed});
  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: label,
    onPressed: onPressed,
    icon: Icon(icon, size: 26),
    style: IconButton.styleFrom(
      backgroundColor: CareColors.primarySoft,
      foregroundColor: CareColors.primaryDark,
      minimumSize: const Size.square(CareSizes.minTouch),
    ),
  );
}

/// The friendly white and green robot.
class SathiRobot extends StatelessWidget {
  const SathiRobot({super.key, this.size = 92});
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(size: Size(size, size), painter: const _RobotPainter()),
  );
}

class _RobotPainter extends CustomPainter {
  const _RobotPainter();

  @override
  void paint(Canvas canvas, Size size) {
    // Drawn on a 100 x 100 grid.
    canvas.scale(size.width / 100, size.height / 100);
    final white = Paint()..color = Colors.white;
    final edge = Paint()
      ..color = CareColors.primaryTint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    final green = Paint()..color = const Color(0xFF3DBB7E);

    canvas.drawCircle(const Offset(50, 52), 46, Paint()..color = CareColors.primarySoft);
    // Antenna.
    canvas.drawLine(
      const Offset(50, 20),
      const Offset(50, 11),
      Paint()
        ..color = CareColors.primary
        ..strokeWidth = 2.6,
    );
    canvas.drawCircle(const Offset(50, 9), 4, green);
    // Body, with a heart.
    final body = RRect.fromRectAndRadius(const Rect.fromLTWH(31, 64, 38, 28), const Radius.circular(14));
    canvas
      ..drawRRect(body, white)
      ..drawRRect(body, edge);
    final heart = Path()
      ..moveTo(50, 85)
      ..cubicTo(40, 78, 42, 71, 46.5, 71.5)
      ..cubicTo(49, 71.8, 50, 74.5, 50, 74.5)
      ..cubicTo(50, 74.5, 51, 71.8, 53.5, 71.5)
      ..cubicTo(58, 71, 60, 78, 50, 85);
    canvas.drawPath(heart, green);
    // Ears and head.
    for (final x in [16.0, 76.0]) {
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, 34, 8, 16), const Radius.circular(4)), green);
    }
    final head = RRect.fromRectAndRadius(const Rect.fromLTWH(21, 19, 58, 46), const Radius.circular(21));
    canvas
      ..drawRRect(head, white)
      ..drawRRect(head, edge);
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(28, 27, 44, 30), const Radius.circular(14)), Paint()..color = CareColors.primaryDeepest);
    final glow = Paint()
      ..color = const Color(0xFF8BF0BE)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    // Smiling eyes and mouth.
    canvas
      ..drawArc(const Rect.fromLTWH(35, 36, 9, 9), math.pi, math.pi, false, glow)
      ..drawArc(const Rect.fromLTWH(56, 36, 9, 9), math.pi, math.pi, false, glow)
      ..drawArc(const Rect.fromLTWH(45, 42, 10, 8), 0.2, math.pi - 0.4, false, glow);
  }

  @override
  bool shouldRepaint(_RobotPainter oldDelegate) => false;
}

class AssistantGreeting extends StatelessWidget {
  const AssistantGreeting({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return Row(
      children: [
        const SathiRobot(),
        const SizedBox(width: CareSpacing.md),
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: CareSpacing.lg, vertical: CareSpacing.lg),
            decoration: const BoxDecoration(
              color: CareColors.primarySoft,
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(CareRadius.tile),
                topRight: Radius.circular(CareRadius.tile),
                bottomRight: Radius.circular(CareRadius.tile),
                bottomLeft: Radius.circular(4),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.assistantNamaste, style: CareText.sectionTitle),
                const SizedBox(height: CareSpacing.xs),
                Text(s.assistantGreeting, style: CareText.featureLabel),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class QuickAction {
  const QuickAction({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
}

/// Four white cards in a row, or two by two when the screen or text size needs it.
class QuickActions extends StatelessWidget {
  const QuickActions({super.key, required this.actions});
  final List<QuickAction> actions;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const gap = CareSpacing.sm;
      final scale = MediaQuery.textScalerOf(context).scale(12.5) / 12.5;
      final oneRow = (box.maxWidth - gap * 3) / 4 >= 76 * scale;
      Widget row(List<QuickAction> items) => IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, a) in items.indexed) ...[
              if (i > 0) const SizedBox(width: gap),
              Expanded(child: _QuickCard(action: a)),
            ],
          ],
        ),
      );
      if (oneRow) return row(actions);
      return Column(children: [row(actions.sublist(0, 2)), const SizedBox(height: gap), row(actions.sublist(2))]);
    },
  );
}

class _QuickCard extends StatelessWidget {
  const _QuickCard({required this.action});
  final QuickAction action;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: DecoratedBox(
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(CareRadius.tile), boxShadow: CareShadows.tile),
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(CareRadius.tile),
          side: const BorderSide(color: CareColors.cardBorder),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: action.onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 14),
            child: Column(
              children: [
                Icon(action.icon, size: 32, color: CareColors.primary),
                const SizedBox(height: CareSpacing.sm),
                Text(
                  action.label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, height: 1.25, color: CareColors.textDark),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// The microphone with a glowing halo and flowing lines on both sides. The lines follow the
/// voice while listening, flow gently while Sathi speaks, and are still otherwise.
class WaveMic extends StatelessWidget {
  const WaveMic({super.key, required this.state, required this.level, required this.pulse, required this.onPressed, this.size = 124});
  final VoiceUiState state;

  /// 0..1.
  final double level;
  final Animation<double> pulse;
  final VoidCallback onPressed;
  final double size;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final listening = state == VoiceUiState.listening;
    return SizedBox(
      height: size * 1.5,
      width: double.infinity,
      child: AnimatedBuilder(
        animation: pulse,
        builder: (context, child) => CustomPaint(
          painter: _WavePainter(
            phase: pulse.value,
            strength: listening
                ? 0.3 + 0.7 * level
                : state == VoiceUiState.speaking
                ? 0.8
                : 0.6,
            buttonRadius: size / 2,
            active: listening || state == VoiceUiState.speaking,
          ),
          child: child,
        ),
        child: Center(
          child: Semantics(
            button: true,
            label: listening ? s.voiceTapToSend : s.voiceIdlePrompt,
            child: Container(
              width: size,
              height: size,
              decoration: const BoxDecoration(
                gradient: assistantGradient,
                shape: BoxShape.circle,
                boxShadow: [BoxShadow(color: Color(0x5528A67A), blurRadius: 24, offset: Offset(0, 8))],
              ),
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: onPressed,
                  child: Center(
                    child: state == VoiceUiState.processing
                        ? SizedBox.square(dimension: size * 0.34, child: const CircularProgressIndicator(color: Colors.white, strokeWidth: 4))
                        : Icon(listening ? Icons.graphic_eq : Icons.mic, size: size * 0.44, color: Colors.white),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WavePainter extends CustomPainter {
  const _WavePainter({required this.phase, required this.strength, required this.buttonRadius, required this.active});
  final double phase;
  final double strength;
  final double buttonRadius;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    const lines = 5;
    for (var i = 0; i < lines; i++) {
      final path = Path();
      for (var x = 0.0; x <= size.width; x += 4) {
        // Pinched at the screen edges and widest next to the button.
        final envelope = math.sin(math.pi * x / size.width);
        final y =
            centre.dy +
            size.height * 0.34 * strength * envelope * math.sin(x / size.width * 4.4 * math.pi + phase * 2 * math.pi + i * 0.55) * (1 - i * 0.14);
        x == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2 - i * 0.25
          ..color = Color.lerp(const Color(0xFF3DBB7E), const Color(0xFF14808A), i / (lines - 1))!.withValues(alpha: 0.6 - i * 0.08),
      );
    }
    final grow = active ? math.sin(phase * math.pi) * 0.14 : 0.0;
    for (final (factor, alpha) in const [(1.42, 0.16), (1.2, 0.28)]) {
      canvas.drawCircle(centre, buttonRadius * (factor + grow * (factor - 1) * 2), Paint()..color = const Color(0xFF8FDDB7).withValues(alpha: alpha));
    }
    canvas.drawCircle(centre, buttonRadius * 1.08, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_WavePainter old) => old.phase != phase || old.strength != strength || old.active != active || old.buttonRadius != buttonRadius;
}

/// "English | हिंदी".
class AssistantLanguageToggle extends StatelessWidget {
  const AssistantLanguageToggle({super.key, required this.language, required this.onChanged});
  final String language;

  /// Null while a change is being saved.
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(CareRadius.pill),
      border: Border.all(color: CareColors.primaryTint),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (code, label) in const [('en', 'English'), ('hi', 'हिंदी')])
          Semantics(
            button: true,
            selected: code == language,
            child: Material(
              color: code == language ? CareColors.primary : Colors.transparent,
              borderRadius: BorderRadius.circular(CareRadius.pill),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: Key('assistant-language-$code'),
                onTap: onChanged == null || code == language ? null : () => onChanged!(code),
                child: Container(
                  constraints: const BoxConstraints(minWidth: 108, minHeight: 44),
                  padding: const EdgeInsets.symmetric(horizontal: CareSpacing.lg),
                  alignment: Alignment.center,
                  child: Text(label, style: CareText.pillLabel.copyWith(fontSize: 16, color: code == language ? Colors.white : CareColors.textDark)),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// The white pill with a keyboard icon, the text field and the round send button.
class AssistantInputBar extends StatelessWidget {
  const AssistantInputBar({super.key, required this.controller, required this.focusNode, required this.onSend});
  final TextEditingController controller;
  final FocusNode focusNode;

  /// Null while the assistant is thinking.
  final VoidCallback? onSend;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(CareSpacing.lg, CareSpacing.sm, CareSpacing.lg, CareSpacing.md),
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(32),
          border: Border.all(color: CareColors.cardBorder),
          boxShadow: CareShadows.card,
        ),
        child: Row(
          children: [
            IconButton(
              tooltip: s.voiceTypeInstead,
              onPressed: focusNode.requestFocus,
              icon: const Icon(Icons.keyboard_outlined, color: CareColors.primaryDark, size: 28),
            ),
            Expanded(
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                maxLength: 500,
                minLines: 1,
                maxLines: 3,
                textInputAction: TextInputAction.send,
                keyboardType: TextInputType.text,
                textCapitalization: TextCapitalization.sentences,
                onSubmitted: (_) => onSend?.call(),
                style: const TextStyle(fontSize: 17, color: CareColors.inputText),
                decoration: InputDecoration(
                  hintText: s.assistantTypeMessage,
                  counterText: '',
                  isDense: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(horizontal: CareSpacing.xs, vertical: CareSpacing.md),
                ),
              ),
            ),
            const SizedBox(width: CareSpacing.xs),
            DecoratedBox(
              decoration: const BoxDecoration(gradient: assistantGradient, shape: BoxShape.circle),
              child: IconButton(
                tooltip: s.voiceSend,
                onPressed: onSend,
                constraints: const BoxConstraints.tightFor(width: 52, height: 52),
                icon: const Icon(Icons.send_rounded, color: Colors.white, size: 26),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class UserBubble extends StatelessWidget {
  const UserBubble({super.key, required this.text, this.partial = false});
  final String text;

  /// Words still being heard.
  final bool partial;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerRight,
    child: Container(
      margin: const EdgeInsets.only(left: 56, top: 6, bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: CareSpacing.lg, vertical: CareSpacing.md),
      decoration: BoxDecoration(
        color: partial ? CareColors.primaryTint : CareColors.primary,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(CareRadius.tile),
          topRight: Radius.circular(CareRadius.tile),
          bottomLeft: Radius.circular(CareRadius.tile),
          bottomRight: Radius.circular(4),
        ),
      ),
      child: Text(
        partial ? '$text…' : text,
        semanticsLabel: '${AppStrings.of(context).youSaid} $text',
        style: TextStyle(fontSize: 17.5, height: 1.35, fontWeight: FontWeight.w500, color: partial ? CareColors.primaryDark : Colors.white),
      ),
    ),
  );
}

class _AssistantRow extends StatelessWidget {
  const _AssistantRow({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SathiRobot(size: 40),
        const SizedBox(width: CareSpacing.sm),
        Flexible(
          child: Container(
            margin: const EdgeInsets.only(right: CareSpacing.xl),
            padding: const EdgeInsets.symmetric(horizontal: CareSpacing.lg, vertical: CareSpacing.md),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(4),
                topRight: Radius.circular(CareRadius.tile),
                bottomLeft: Radius.circular(CareRadius.tile),
                bottomRight: Radius.circular(CareRadius.tile),
              ),
              border: Border.all(color: CareColors.cardBorder),
              boxShadow: CareShadows.tile,
            ),
            child: child,
          ),
        ),
      ],
    ),
  );
}

class AssistantBubble extends StatelessWidget {
  const AssistantBubble({super.key, required this.reply});
  final AssistantReply reply;

  @override
  Widget build(BuildContext context) => _AssistantRow(
    child: Text(
      reply.response,
      style: TextStyle(fontSize: 17.5, height: 1.4, fontWeight: reply.expectsReply ? FontWeight.w700 : FontWeight.w500, color: CareColors.textDark),
    ),
  );
}

/// Three dots while the answer is on its way.
class ThinkingBubble extends StatelessWidget {
  const ThinkingBubble({super.key, required this.pulse});
  final Animation<double> pulse;

  @override
  Widget build(BuildContext context) => _AssistantRow(
    child: Semantics(
      label: AppStrings.of(context).voiceThinking,
      child: AnimatedBuilder(
        animation: pulse,
        builder: (context, _) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < 3; i++)
              Container(
                width: 10,
                height: 10,
                margin: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: CareColors.primary.withValues(alpha: 0.35 + 0.6 * (0.5 + 0.5 * math.sin(pulse.value * 2 * math.pi - i * 0.9))),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class NoteBubble extends StatelessWidget {
  const NoteBubble({super.key, required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: CareSpacing.xs),
    child: CareInlineError(message: text),
  );
}

/// "Medicine details", "Call my daughter", … under the More services card.
class SuggestionSheet extends StatelessWidget {
  const SuggestionSheet({super.key, required this.suggestions});
  final List<String> suggestions;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(CareSpacing.xl, 0, CareSpacing.xl, CareSpacing.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(header: true, child: Text(s.voiceTryThese, style: CareText.sectionTitle)),
            const SizedBox(height: CareSpacing.md),
            for (final phrase in suggestions)
              ListTile(
                contentPadding: EdgeInsets.zero,
                minTileHeight: 52,
                leading: const Icon(Icons.chat_bubble_outline, color: CareColors.primary),
                title: Text(phrase, style: CareText.featureLabel),
                onTap: () => Navigator.of(context).pop(phrase),
              ),
          ],
        ),
      ),
    );
  }
}
