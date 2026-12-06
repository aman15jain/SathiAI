import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/services/voice_input_service.dart';
import '../../../core/services/voice_output_service.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../core/utils/locale_mapping.dart';
import '../../../shared/widgets/care/care_states.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/domain/app_user.dart';
import '../application/assistant_conversation.dart';
import '../application/voice_action_executor.dart';
import '../data/voice_repository.dart';
import '../domain/voice_models.dart';
import 'assistant_widgets.dart';

/// The SathiAI assistant: one screen for typing and talking, whichever AI provider (Sarvam or
/// Gemini) the server uses. Push-to-talk only: the microphone opens when the user taps it (or,
/// at most twice in a row, straight after the assistant asked a question) and never listens in
/// the background.
///
/// The backend decides what every utterance means and authorises it; this screen shows
/// and speaks the reply and runs only the allow-listed actions in [VoiceActionExecutor].
/// Confirmations ("Shall I mark it taken?") are answered with Yes/No buttons or by voice —
/// an unclear answer never executes anything (the backend asks again).
class VoiceScreen extends ConsumerStatefulWidget {
  const VoiceScreen({super.key, this.popup = false});

  /// Shown in a panel over another screen: the header has a close button instead of back.
  final bool popup;

  @override
  ConsumerState<VoiceScreen> createState() => _VoiceScreenState();
}

class _VoiceScreenState extends ConsumerState<VoiceScreen> with SingleTickerProviderStateMixin {
  static const _maxAutoListens = 2;

  VoiceUiState _state = VoiceUiState.idle;

  /// The newest reply of this visit; its Yes/No buttons and choices are shown.
  AssistantReply? _lastReply;
  String? _errorMessage;
  String? _partial;
  double _level = 0;
  int _autoListens = 0;
  bool _savingLanguage = false;

  /// Bumped whenever the user interrupts, so a flow that is still running stops quietly.
  int _generation = 0;
  final _textController = TextEditingController();
  final _textFocus = FocusNode();
  final _scroll = ScrollController();
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  AppUser? get _user => switch (ref.read(authControllerProvider)) {
    AuthAuthenticated(user: final user) => user,
    _ => null,
  };
  String get _language => _user?.preferredLanguage ?? 'en';
  AssistantConversationController get _conversation => ref.read(assistantConversationProvider.notifier);

  // Kept so dispose() can stop them (ref can't be used once the widget is unmounting).
  late final VoiceInputService _input = ref.read(voiceInputServiceProvider);
  late final VoiceOutputService _output = ref.read(voiceOutputServiceProvider);

  @override
  void initState() {
    super.initState();
    _input;
    _output;
    if (ref.read(assistantConversationProvider).turns.isNotEmpty) _scrollToEnd();
  }

  @override
  void dispose() {
    _generation++;
    // Never leave the microphone or speech running after leaving the screen.
    _input.cancel();
    _output.stop();
    _pulse.dispose();
    _textController.dispose();
    _textFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _setState(VoiceUiState s) {
    if (!mounted) return;
    setState(() => _state = s);
    if (s == VoiceUiState.idle || s == VoiceUiState.error) {
      _pulse.stop();
      _pulse.value = 0;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat();
    }
  }

  // ---- Flow ---------------------------------------------------------------------------

  Future<void> _onMicPressed() async {
    _textFocus.unfocus();
    // Tapping again while listening means "I'm done": send what was heard.
    if (_state == VoiceUiState.listening) return _input.finish();
    // Tapping while the assistant is thinking or talking interrupts it and listens straight away.
    if (_state == VoiceUiState.speaking || _state == VoiceUiState.processing) await _stop();
    await _listen(auto: false);
  }

  Future<void> _listen({required bool auto}) async {
    if (!auto) _autoListens = 0;
    final gen = ++_generation;
    await _output.stop();
    if (!mounted || gen != _generation) return;
    setState(() {
      _errorMessage = null;
      _partial = null;
      _level = 0;
    });
    _setState(VoiceUiState.listening);

    final heard = await _input.listen(
      localeId: speechToTextLocale(_language),
      onSoundLevel: (l) {
        if (!mounted || gen != _generation) return;
        // speech_to_text reports roughly -2..10 on Android and 0..1 on other platforms.
        setState(() => _level = (l > 1 ? (l + 2) / 12 : l).clamp(0.0, 1.0));
      },
      onPartial: (w) {
        if (!mounted || gen != _generation) return;
        setState(() => _partial = w);
        _scrollToEnd();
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
    final sessionId = ref.read(assistantConversationProvider).sessionId;
    _conversation.add(AssistantTurn.user(text));
    setState(() {
      _partial = null;
      _errorMessage = null;
    });
    _scrollToEnd();
    _setState(VoiceUiState.processing);

    AssistantReply reply;
    try {
      reply = await ref.read(voiceRepositoryProvider).command(text, language: _language, sessionId: sessionId);
    } catch (e) {
      if (!mounted || g != _generation) return;
      setState(() => _errorMessage = AppFailure.fromError(e).message);
      _setState(VoiceUiState.error);
      return;
    }
    if (!mounted || g != _generation) return;

    final executor = VoiceActionExecutor(ref);
    _conversation.add(AssistantTurn.assistant(reply));
    setState(() => _lastReply = reply);
    executor.refresh(reply.refresh);
    _scrollToEnd();

    final action = reply.action;
    if (action?.type == 'TRIGGER_SOS') {
      // Never make someone in trouble wait for the sentence to finish.
      final speaking = _speak(reply, g);
      await executor.execute(context, action!);
      await speaking;
      _autoListens = 0;
      return;
    }
    if (action?.type == 'STOP_SPEAKING') {
      _setState(VoiceUiState.idle);
    } else {
      await _speak(reply, g);
    }
    if (!mounted || g != _generation) return;

    if (action != null) {
      final problem = await executor.execute(context, action);
      if (problem != null && mounted) {
        _conversation.add(AssistantTurn.note(problem));
        _scrollToEnd();
      }
      _autoListens = 0;
      return;
    }

    // The assistant asked a question: listen for the answer, but only a couple of times in
    // a row so the microphone never keeps reopening on its own.
    if (spoken && reply.expectsReply && _autoListens < _maxAutoListens) {
      _autoListens++;
      await _listen(auto: true);
    } else {
      _autoListens = 0;
    }
  }

  Future<void> _speak(AssistantReply reply, int gen) async {
    _setState(VoiceUiState.speaking);
    await _output.speak(reply.speech ?? reply.response, languageCode: ttsLocale(reply.language));
    if (mounted && gen == _generation) _setState(VoiceUiState.idle);
  }

  Future<void> _stop() async {
    _generation++;
    _autoListens = 0;
    await _input.cancel();
    await _output.stop();
    if (!mounted) return;
    setState(() {
      _partial = null;
      _level = 0;
    });
    _setState(VoiceUiState.idle);
  }

  Future<void> _repeat() async {
    final reply = _lastReply;
    if (reply != null) await _speak(reply, ++_generation);
  }

  Future<void> _startOver() async {
    await _stop();
    if (!mounted) return;
    _conversation.clear();
    setState(() {
      _lastReply = null;
      _errorMessage = null;
    });
  }

  /// Typed text, a quick action, a suggestion or a tapped answer: interrupts whatever is going on.
  Future<void> _sendTapped(String text) async {
    await _stop();
    if (mounted) await _send(text);
  }

  void _submitTyped() {
    final text = _textController.text.trim();
    if (text.isEmpty) return;
    _textController.clear();
    unawaited(_sendTapped(text));
  }

  Future<void> _changeLanguage(String code) async {
    setState(() => _savingLanguage = true);
    try {
      await ref.read(authControllerProvider.notifier).updateProfile(preferredLanguage: code);
    } catch (e) {
      if (mounted) setState(() => _errorMessage = AppFailure.fromError(e).message);
    } finally {
      if (mounted) setState(() => _savingLanguage = false);
    }
  }

  Future<void> _showMore(List<String> suggestions) async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => SuggestionSheet(suggestions: suggestions),
    );
    if (picked != null && mounted) await _sendTapped(picked);
  }

  void _showInfo() {
    final s = AppStrings.of(context);
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(s.assistantInfoTitle),
        content: SingleChildScrollView(child: Text('${s.assistantInfoBody}\n\n${s.voicePrivacyNote}', style: CareText.cardBody)),
        actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: Text(MaterialLocalizations.of(context).okButtonLabel))],
      ),
    );
  }

  void _back() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(_user?.role == AppRole.caregiver ? '/caregiver' : '/home');
    }
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  // ---- UI -----------------------------------------------------------------------------

  String _statusLabel(AppStrings s, {required bool followUp, required String idle}) => switch (_state) {
    VoiceUiState.listening => s.voiceListening,
    VoiceUiState.processing => s.voiceThinking,
    VoiceUiState.speaking => s.voiceSpeaking,
    _ => followUp ? s.voiceFollowUp : idle,
  };

  Widget _status(String label, {double size = 18}) => Semantics(
    liveRegion: true,
    child: Text(
      label,
      textAlign: TextAlign.center,
      style: TextStyle(fontSize: size, fontWeight: FontWeight.w800, color: CareColors.textDark),
    ),
  );

  Widget _welcome(AppStrings s, {required bool caregiver, required String language}) {
    final busy = _state == VoiceUiState.processing;
    QuickAction ask(IconData icon, String label, String phrase) => QuickAction(icon: icon, label: label, onTap: busy ? null : () => _sendTapped(phrase));
    return ListView(
      key: const Key('assistant-welcome'),
      padding: const EdgeInsets.fromLTRB(CareSpacing.md, CareSpacing.sm, CareSpacing.md, CareSpacing.md),
      children: [
        const AssistantGreeting(),
        const SizedBox(height: CareSpacing.lg),
        QuickActions(
          actions: [
            ask(Icons.medication_outlined, s.quickMedicine, caregiver ? s.askWhoMissed : s.askMedicineInfo),
            ask(Icons.monitor_heart_outlined, s.quickHealth, caregiver ? s.askEldersSummary : s.askHealthSummary),
            ask(Icons.calendar_month_outlined, s.quickBookings, s.askBookings),
            QuickAction(
              icon: Icons.grid_view_rounded,
              label: s.quickMore,
              onTap: busy ? null : () => _showMore(caregiver ? s.voiceCaregiverSuggestions : s.voiceSuggestions),
            ),
          ],
        ),
        const SizedBox(height: CareSpacing.lg),
        WaveMic(state: _state, level: _level, pulse: _pulse, onPressed: _onMicPressed),
        const SizedBox(height: CareSpacing.sm),
        _status(_statusLabel(s, followUp: false, idle: s.assistantTapWave), size: 22),
        const SizedBox(height: CareSpacing.xs),
        Text(
          _state == VoiceUiState.listening ? (_partial ?? s.voiceTapToSend) : s.assistantTapWaveHint,
          textAlign: TextAlign.center,
          style: CareText.cardBody,
        ),
        const SizedBox(height: CareSpacing.md),
        Center(
          child: _state == VoiceUiState.listening
              ? OutlinedButton.icon(onPressed: _stop, icon: const Icon(Icons.close), label: Text(s.cancel))
              : AssistantLanguageToggle(language: language, onChanged: _savingLanguage ? null : _changeLanguage),
        ),
        const SizedBox(height: CareSpacing.md),
        Text(
          s.voicePrivacyNote,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: CareColors.textMuted),
        ),
      ],
    );
  }

  Widget _chat(AppStrings s, List<AssistantTurn> turns) => ListView(
    key: const Key('assistant-chat'),
    controller: _scroll,
    padding: const EdgeInsets.fromLTRB(CareSpacing.lg, CareSpacing.sm, CareSpacing.lg, CareSpacing.md),
    children: [
      for (final t in turns)
        if (t.fromUser) UserBubble(text: t.text!) else if (t.note) NoteBubble(text: t.text!) else AssistantBubble(reply: t.reply!),
      if (_partial?.isNotEmpty ?? false) UserBubble(text: _partial!, partial: true),
      if (_state == VoiceUiState.processing) ThinkingBubble(pulse: _pulse),
    ],
  );

  /// The microphone under a conversation, with Repeat and Stop beside it.
  Widget _compactControls(AppStrings s, {required bool followUp}) {
    final active = _state != VoiceUiState.idle && _state != VoiceUiState.error;
    Widget side(IconData icon, String label, VoidCallback? onPressed) => SizedBox(
      width: 92,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(foregroundColor: CareColors.primaryDark, padding: const EdgeInsets.symmetric(vertical: CareSpacing.sm)),
        child: Column(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 28), Text(label, textAlign: TextAlign.center)]),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: CareSpacing.sm),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              side(Icons.replay, s.voiceRepeat, _lastReply != null && !active ? _repeat : null),
              Expanded(
                child: WaveMic(state: _state, level: _level, pulse: _pulse, onPressed: _onMicPressed, size: 72),
              ),
              side(Icons.stop_circle_outlined, s.voiceStop, active ? _stop : null),
            ],
          ),
          _status(_statusLabel(s, followUp: followUp, idle: s.voiceIdlePrompt), size: 15),
        ],
      ),
    );
  }

  Widget _confirmButtons(AppStrings s, AssistantReply reply) {
    final hindi = reply.style == 'hi';
    return Padding(
      padding: const EdgeInsets.fromLTRB(CareSpacing.lg, CareSpacing.sm, CareSpacing.lg, 0),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: CareSizes.buttonHeight,
              child: FilledButton.icon(
                onPressed: () => _sendTapped(hindi ? 'हाँ' : 'yes'),
                icon: const Icon(Icons.check),
                label: Text(s.voiceYes, style: const TextStyle(fontSize: 20)),
              ),
            ),
          ),
          const SizedBox(width: CareSpacing.md),
          Expanded(
            child: SizedBox(
              height: CareSizes.buttonHeight,
              child: OutlinedButton.icon(
                onPressed: () => _sendTapped(hindi ? 'नहीं' : 'no'),
                icon: const Icon(Icons.close),
                label: Text(s.voiceNo, style: const TextStyle(fontSize: 20)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _options(List<String> options) => Padding(
    padding: const EdgeInsets.fromLTRB(CareSpacing.lg, CareSpacing.sm, CareSpacing.lg, 0),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 130),
      child: SingleChildScrollView(
        child: Wrap(
          spacing: CareSpacing.sm,
          runSpacing: CareSpacing.sm,
          children: [
            for (final o in options)
              ActionChip(
                label: Text(o, style: const TextStyle(fontSize: 18)),
                padding: const EdgeInsets.all(10),
                onPressed: () => _sendTapped(o),
              ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final turns = ref.watch(assistantConversationProvider).turns;
    final auth = ref.watch(authControllerProvider);
    final user = auth is AuthAuthenticated ? auth.user : null;
    final reply = _lastReply;
    final busy = _state == VoiceUiState.processing;
    final awaiting = _state != VoiceUiState.listening && reply != null && reply.expectsReply ? reply.awaiting : null;
    // With the keyboard open there is only room for the conversation and the text box.
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0;

    return Scaffold(
      backgroundColor: Colors.white,
      body: AssistantBackground(
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Column(
                children: [
                  AssistantHeader(popup: widget.popup, onBack: _back, onInfo: _showInfo, onStartOver: turns.isEmpty ? null : _startOver),
                  Expanded(
                    child: turns.isEmpty
                        ? _welcome(s, caregiver: user?.role == AppRole.caregiver, language: user?.preferredLanguage == 'hi' ? 'hi' : 'en')
                        : _chat(s, turns),
                  ),
                  if (_errorMessage != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: CareSpacing.lg),
                      child: CareInlineError(message: _errorMessage!),
                    ),
                  if (awaiting == 'CONFIRMATION' && !busy) _confirmButtons(s, reply!),
                  if (awaiting == 'CHOICE' && reply!.options.isNotEmpty && !busy) _options(reply.options),
                  if (turns.isNotEmpty && !typing) _compactControls(s, followUp: awaiting != null),
                  AssistantInputBar(controller: _textController, focusNode: _textFocus, onSend: busy ? null : _submitTyped),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
