import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/care/care_states.dart';
import '../../../shared/widgets/care/care_pill.dart';
import '../../../shared/widgets/care/care_connect_logo.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../core/errors/app_failure.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/services/voice_input_service.dart';
import '../../../core/services/voice_output_service.dart';
import '../../../core/utils/locale_mapping.dart';
import '../../auth/application/auth_controller.dart';
import '../application/voice_action_executor.dart';
import '../data/voice_repository.dart';
import '../domain/voice_models.dart';

enum VoiceUiState { idle, listening, processing, speaking, error }

class _Turn {
  const _Turn.user(this.text) : reply = null, note = false;
  const _Turn.assistant(AssistantReply this.reply) : text = null, note = false;
  const _Turn.note(String this.text) : reply = null, note = true;

  final String? text;
  final AssistantReply? reply;
  final bool note;
  bool get fromUser => reply == null && !note;
}

/// The conversational voice assistant ("Sathi"). Push-to-talk only: the microphone opens
/// when the user taps it (or, at most twice in a row, straight after the assistant asked a
/// question) and never listens in the background.
///
/// The backend decides what every utterance means and authorises it; this screen shows
/// and speaks the reply and runs only the allow-listed actions in [VoiceActionExecutor].
/// Confirmations ("Shall I mark it taken?") are answered with Yes/No buttons or by voice —
/// an unclear answer never executes anything (the backend asks again).
class VoiceScreen extends ConsumerStatefulWidget {
  const VoiceScreen({super.key});

  @override
  ConsumerState<VoiceScreen> createState() => _VoiceScreenState();
}

class _VoiceScreenState extends ConsumerState<VoiceScreen>
    with SingleTickerProviderStateMixin {
  static const _maxAutoListens = 2;

  VoiceUiState _state = VoiceUiState.idle;
  final List<_Turn> _turns = [];
  AssistantReply? _lastReply;
  String? _sessionId;
  String? _errorMessage;
  String? _partial;
  double _level = 0;
  int _autoListens = 0;

  /// Bumped whenever the user interrupts, so a flow that is still running stops quietly.
  int _generation = 0;
  bool _typing = false;
  final _textController = TextEditingController();
  final _scroll = ScrollController();
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  String get _language => switch (ref.read(authControllerProvider)) {
    AuthAuthenticated(user: final user) => user.preferredLanguage,
    _ => 'en',
  };

  // Kept so dispose() can stop them (ref can't be used once the widget is unmounting).
  late final VoiceInputService _input = ref.read(voiceInputServiceProvider);
  late final VoiceOutputService _output = ref.read(voiceOutputServiceProvider);

  @override
  void initState() {
    super.initState();
    _input;
    _output;
  }

  @override
  void dispose() {
    _generation++;
    // Never leave the microphone or speech running after leaving the screen.
    _input.cancel();
    _output.stop();
    _pulse.dispose();
    _textController.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _setState(VoiceUiState s) {
    if (!mounted) return;
    setState(() => _state = s);
    if (s == VoiceUiState.listening || s == VoiceUiState.speaking) {
      if (!_pulse.isAnimating) _pulse.repeat();
    } else {
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  // ---- Flow ---------------------------------------------------------------------------

  Future<void> _onMicPressed() async {
    if (_state == VoiceUiState.listening) return _stop();
    // Tapping while the assistant is thinking or talking interrupts it and listens straight away.
    if (_state == VoiceUiState.speaking || _state == VoiceUiState.processing) {
      await _stop();
    }
    await _listen(auto: false);
  }

  Future<void> _listen({required bool auto}) async {
    if (!auto) _autoListens = 0;
    final gen = ++_generation;
    await ref.read(voiceOutputServiceProvider).stop();
    setState(() {
      _errorMessage = null;
      _partial = null;
      _level = 0;
    });
    _setState(VoiceUiState.listening);

    final heard = await ref
        .read(voiceInputServiceProvider)
        .listen(
          localeId: speechToTextLocale(_language),
          onSoundLevel: (l) {
            if (mounted && gen == _generation) setState(() => _level = l);
          },
          onPartial: (w) {
            if (mounted && gen == _generation) setState(() => _partial = w);
          },
        );
    if (!mounted || gen != _generation) return;

    final text = heard.text;
    if (text == null) {
      final s = AppStrings.of(context);
      setState(() {
        _errorMessage = switch (heard.error) {
          VoiceListenError.permissionDenied => s.voiceMicDenied,
          VoiceListenError.unavailable => s.voiceUnavailable,
          VoiceListenError.network => s.voiceNetworkError,
          _ => s.didntCatch,
        };
        _partial = null;
      });
      _setState(VoiceUiState.error);
      return;
    }
    await _send(text, gen: gen, spoken: true);
  }

  Future<void> _send(String text, {int? gen, bool spoken = false}) async {
    final g = gen ?? ++_generation;
    setState(() {
      _turns.add(_Turn.user(text));
      _partial = null;
      _errorMessage = null;
    });
    _scrollToEnd();
    _setState(VoiceUiState.processing);

    AssistantReply reply;
    try {
      reply = await ref
          .read(voiceRepositoryProvider)
          .command(text, language: _language, sessionId: _sessionId);
    } catch (e) {
      if (!mounted || g != _generation) return;
      setState(() => _errorMessage = AppFailure.fromError(e).message);
      _setState(VoiceUiState.error);
      return;
    }
    if (!mounted || g != _generation) return;

    final executor = VoiceActionExecutor(ref);
    setState(() {
      _sessionId = reply.sessionId ?? _sessionId;
      _lastReply = reply;
      _turns.add(_Turn.assistant(reply));
    });
    executor.refresh(reply.refresh);
    _scrollToEnd();

    final stopNow = reply.action?.type == 'STOP_SPEAKING';
    if (!stopNow) {
      _setState(VoiceUiState.speaking);
      await ref
          .read(voiceOutputServiceProvider)
          .speak(reply.response, languageCode: ttsLocale(reply.language));
      if (!mounted || g != _generation) return;
    }
    _setState(VoiceUiState.idle);

    final action = reply.action;
    if (action != null) {
      if (!mounted) return;
      final problem = await executor.execute(context, action);
      if (problem != null && mounted) {
        setState(() => _turns.add(_Turn.note(problem)));
        _scrollToEnd();
      }
      _autoListens = 0;
      return;
    }

    // The assistant asked a question: listen for the answer, but only a couple of times in
    // a row so the microphone never keeps reopening on its own.
    if (spoken &&
        reply.expectsReply &&
        _autoListens < _maxAutoListens &&
        mounted &&
        g == _generation) {
      _autoListens++;
      await _listen(auto: true);
    } else {
      _autoListens = 0;
    }
  }

  Future<void> _stop() async {
    _generation++;
    _autoListens = 0;
    await ref.read(voiceInputServiceProvider).cancel();
    await ref.read(voiceOutputServiceProvider).stop();
    if (!mounted) return;
    setState(() {
      _partial = null;
      _level = 0;
    });
    _setState(VoiceUiState.idle);
  }

  Future<void> _repeat() async {
    final reply = _lastReply;
    if (reply == null) return;
    final gen = ++_generation;
    _setState(VoiceUiState.speaking);
    await ref
        .read(voiceOutputServiceProvider)
        .speak(reply.response, languageCode: ttsLocale(reply.language));
    if (mounted && gen == _generation) _setState(VoiceUiState.idle);
  }

  void _startOver() {
    _stop();
    setState(() {
      _turns.clear();
      _lastReply = null;
      _sessionId = null;
      _errorMessage = null;
    });
  }

  void _submitTyped() {
    final text = _textController.text.trim();
    if (text.isEmpty) return;
    _textController.clear();
    ref.read(voiceOutputServiceProvider).stop();
    _send(text);
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  // ---- UI -----------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final busy = _state == VoiceUiState.processing;
    final reply = _lastReply;
    final awaiting =
        _state != VoiceUiState.listening && reply != null && reply.expectsReply
        ? reply.awaiting
        : null;

    return Scaffold(
      appBar: AppBar(
        title: Text(s.voiceAssistant),
        actions: [
          if (_turns.isNotEmpty)
            IconButton(
              tooltip: s.voiceNewChat,
              icon: const Icon(Icons.refresh),
              onPressed: _startOver,
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _turns.isEmpty
                  ? _IdleHints(onPick: busy ? null : (t) => _send(t))
                  : ListView(
                      controller: _scroll,
                      padding: const EdgeInsets.fromLTRB(
                        CareSpacing.lg,
                        CareSpacing.md,
                        CareSpacing.lg,
                        CareSpacing.md,
                      ),
                      children: [
                        for (final t in _turns)
                          if (t.fromUser)
                            _TranscriptCard(transcript: t.text!)
                          else if (t.note)
                            _NoteCard(text: t.text!)
                          else
                            _ResponseCard(reply: t.reply!),
                        if (_partial != null && _partial!.isNotEmpty)
                          _PartialText(text: _partial!),
                      ],
                    ),
            ),
            if (_errorMessage != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: CareSpacing.lg),
                child: CareInlineError(message: _errorMessage!),
              ),
            if (awaiting == 'CONFIRMATION' && !busy)
              _ConfirmButtons(
                onYes: () => _send(reply?.style == 'hi' ? 'हाँ' : 'yes'),
                onNo: () => _send(reply?.style == 'hi' ? 'नहीं' : 'no'),
              ),
            if (awaiting == 'CHOICE' && reply!.options.isNotEmpty && !busy)
              _OptionChips(options: reply.options, onPick: _send),
            _ControlsPanel(
              state: _state,
              level: _level,
              pulse: _pulse,
              followUp: awaiting != null,
              canRepeat: reply != null && _state == VoiceUiState.idle,
              onMic: _onMicPressed,
              onStop: _stop,
              onRepeat: _repeat,
              onType: () => setState(() => _typing = !_typing),
            ),
            if (_typing)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  CareSpacing.lg,
                  0,
                  CareSpacing.lg,
                  CareSpacing.md,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _textController,
                        autofocus: true,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _submitTyped(),
                        decoration: InputDecoration(
                          hintText: s.voiceTypeHint,
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: CareSpacing.sm),
                    IconButton.filled(
                      tooltip: s.voiceSend,
                      iconSize: 28,
                      icon: const Icon(Icons.send),
                      onPressed: busy ? null : _submitTyped,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ControlsPanel extends StatelessWidget {
  const _ControlsPanel({
    required this.state,
    required this.level,
    required this.pulse,
    required this.followUp,
    required this.canRepeat,
    required this.onMic,
    required this.onStop,
    required this.onRepeat,
    required this.onType,
  });

  final VoiceUiState state;
  final double level;
  final Animation<double> pulse;
  final bool followUp;
  final bool canRepeat;
  final VoidCallback onMic;
  final VoidCallback onStop;
  final VoidCallback onRepeat;
  final VoidCallback onType;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final label = switch (state) {
      VoiceUiState.listening => s.voiceListening,
      VoiceUiState.processing => s.voiceThinking,
      VoiceUiState.speaking => s.voiceSpeaking,
      _ => followUp ? s.voiceFollowUp : s.voiceIdlePrompt,
    };
    final active =
        state == VoiceUiState.listening ||
        state == VoiceUiState.speaking ||
        state == VoiceUiState.processing;

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        CareSpacing.lg,
        CareSpacing.sm,
        CareSpacing.lg,
        CareSpacing.md,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              label,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
              textAlign: TextAlign.center,
            ),
          ),
          SizedBox(
            height: 36,
            child:
                state == VoiceUiState.listening ||
                    state == VoiceUiState.speaking
                ? _Waveform(
                    level: level,
                    pulse: pulse,
                    speaking: state == VoiceUiState.speaking,
                  )
                : null,
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _SideButton(
                icon: Icons.replay,
                label: s.voiceRepeat,
                onPressed: canRepeat ? onRepeat : null,
              ),
              _MicButton(state: state, pulse: pulse, onPressed: onMic),
              active
                  ? _SideButton(
                      icon: Icons.stop_circle_outlined,
                      label: s.voiceStop,
                      onPressed: onStop,
                    )
                  : _SideButton(
                      icon: Icons.keyboard,
                      label: s.voiceTypeInstead,
                      onPressed: onType,
                    ),
            ],
          ),
          const SizedBox(height: CareSpacing.xs),
          Text(
            s.voicePrivacyNote,
            style: Theme.of(context).textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

class _MicButton extends StatelessWidget {
  const _MicButton({
    required this.state,
    required this.pulse,
    required this.onPressed,
  });
  final VoiceUiState state;
  final Animation<double> pulse;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final listening = state == VoiceUiState.listening;
    final color = listening ? CareColors.danger : CareColors.primaryDark;
    return Semantics(
      button: true,
      label: listening
          ? AppStrings.of(context).voiceStop
          : AppStrings.of(context).voiceIdlePrompt,
      child: AnimatedBuilder(
        animation: pulse,
        builder: (context, child) {
          final t = pulse.value;
          final halo =
              state == VoiceUiState.listening || state == VoiceUiState.speaking
              ? 14 + 12 * math.sin(t * math.pi)
              : 12.0;
          return Container(
            padding: EdgeInsets.all(halo),
            decoration: BoxDecoration(
              color: listening ? CareColors.dangerSoft : CareColors.primarySoft,
              shape: BoxShape.circle,
            ),
            child: child,
          );
        },
        child: SizedBox(
          width: 132,
          height: 132,
          child: ElevatedButton(
            onPressed: onPressed,
            style: ElevatedButton.styleFrom(
              backgroundColor: color,
              foregroundColor: Colors.white,
              shape: const CircleBorder(),
              elevation: 6,
              shadowColor: CareColors.primaryDark,
              padding: EdgeInsets.zero,
            ),
            child: state == VoiceUiState.processing
                ? const SizedBox(
                    width: 44,
                    height: 44,
                    child: CircularProgressIndicator(
                      color: Colors.white,
                      strokeWidth: 4,
                    ),
                  )
                : Icon(
                    listening
                        ? Icons.graphic_eq
                        : state == VoiceUiState.speaking
                        ? Icons.volume_up
                        : Icons.mic,
                    size: 56,
                  ),
          ),
        ),
      ),
    );
  }
}

class _SideButton extends StatelessWidget {
  const _SideButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onPressed,
      child: SizedBox(
        width: 96,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton.outlined(
              iconSize: 30,
              padding: const EdgeInsets.all(14),
              tooltip: label,
              icon: Icon(icon),
              onPressed: onPressed,
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
              maxLines: 2,
            ),
          ],
        ),
      ),
    );
  }
}

/// Bars that follow the microphone level while listening, or a gentle wave while speaking.
class _Waveform extends StatelessWidget {
  const _Waveform({
    required this.level,
    required this.pulse,
    required this.speaking,
  });
  final double level;
  final Animation<double> pulse;
  final bool speaking;

  @override
  Widget build(BuildContext context) {
    // speech_to_text reports roughly -2..10 on Android and 0..1 on other platforms.
    final norm = level > 1
        ? ((level + 2) / 12).clamp(0.0, 1.0)
        : level.clamp(0.0, 1.0);
    return AnimatedBuilder(
      animation: pulse,
      builder: (context, _) => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < 9; i++)
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 3),
              width: 6,
              height:
                  6 +
                  26 *
                      ((speaking ? 0.5 : norm) *
                          (0.4 +
                              0.6 *
                                  (0.5 +
                                      0.5 *
                                          math.sin(
                                            pulse.value * 2 * math.pi + i * 0.9,
                                          )))),
              decoration: BoxDecoration(
                color: speaking ? CareColors.primary : CareColors.danger,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
        ],
      ),
    );
  }
}

class _ConfirmButtons extends StatelessWidget {
  const _ConfirmButtons({required this.onYes, required this.onNo});
  final VoidCallback onYes;
  final VoidCallback onNo;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        CareSpacing.lg,
        CareSpacing.sm,
        CareSpacing.lg,
        0,
      ),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 60,
              child: FilledButton.icon(
                onPressed: onYes,
                icon: const Icon(Icons.check),
                label: Text(s.voiceYes, style: const TextStyle(fontSize: 20)),
              ),
            ),
          ),
          const SizedBox(width: CareSpacing.md),
          Expanded(
            child: SizedBox(
              height: 60,
              child: OutlinedButton.icon(
                onPressed: onNo,
                icon: const Icon(Icons.close),
                label: Text(s.voiceNo, style: const TextStyle(fontSize: 20)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _OptionChips extends StatelessWidget {
  const _OptionChips({required this.options, required this.onPick});
  final List<String> options;
  final void Function(String) onPick;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        CareSpacing.lg,
        CareSpacing.sm,
        CareSpacing.lg,
        0,
      ),
      child: Wrap(
        spacing: CareSpacing.sm,
        runSpacing: CareSpacing.sm,
        children: [
          for (final o in options)
            ActionChip(
              label: Text(o, style: const TextStyle(fontSize: 18)),
              padding: const EdgeInsets.all(10),
              onPressed: () => onPick(o),
            ),
        ],
      ),
    );
  }
}

class _IdleHints extends StatelessWidget {
  const _IdleHints({required this.onPick});
  final void Function(String)? onPick;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    return ListView(
      padding: const EdgeInsets.all(CareSpacing.lg),
      children: [
        const Center(child: CareConnectMark(size: 56)),
        const SizedBox(height: CareSpacing.md),
        Text(
          s.tapMic,
          style: Theme.of(context).textTheme.titleLarge,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: CareSpacing.lg),
        Text(
          s.voiceTryThese,
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: CareSpacing.sm),
        Wrap(
          spacing: CareSpacing.sm,
          runSpacing: CareSpacing.sm,
          children: [
            for (final phrase in s.voiceSuggestions)
              ActionChip(
                avatar: const Icon(Icons.chat_bubble_outline, size: 18),
                label: Text(phrase, style: const TextStyle(fontSize: 16)),
                onPressed: onPick == null ? null : () => onPick!(phrase),
              ),
          ],
        ),
      ],
    );
  }
}

class _TranscriptCard extends StatelessWidget {
  const _TranscriptCard({required this.transcript});
  final String transcript;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(CareSpacing.lg),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const CareIconTile(icon: Icons.person, size: 40, circle: true),
            const SizedBox(width: CareSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    AppStrings.of(context).youSaid,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    '"$transcript"',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PartialText extends StatelessWidget {
  const _PartialText({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(CareSpacing.sm),
    child: Text(
      '$text…',
      style: Theme.of(context).textTheme.titleMedium
          ?.copyWith(fontStyle: FontStyle.italic, color: CareColors.textMuted),
    ),
  );
}

class _ResponseCard extends StatelessWidget {
  const _ResponseCard({required this.reply});
  final AssistantReply reply;

  @override
  Widget build(BuildContext context) {
    final question = reply.expectsReply;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: CareSpacing.sm - 2),
      padding: const EdgeInsets.all(CareSpacing.lg),
      decoration: BoxDecoration(
        color: question ? CareColors.accentBlueSoft : CareColors.primarySoft,
        borderRadius: BorderRadius.circular(CareRadius.card),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const CareConnectMark(size: 40),
          const SizedBox(width: CareSpacing.md),
          Expanded(
            child: Text(
              reply.response,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class _NoteCard extends StatelessWidget {
  const _NoteCard({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: CareSpacing.xs),
    child: CareInlineError(message: text),
  );
}
