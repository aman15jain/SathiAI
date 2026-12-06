import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'cloud_voice_input_service.dart';
import 'speech_api.dart';

/// Why listening produced no words, so the screen can say something useful.
enum VoiceListenError {
  /// The microphone permission was refused (or speech recognition is disabled).
  permissionDenied,

  /// This device or browser has no speech recognition.
  unavailable,

  /// Listening worked but nothing was understood.
  noMatch,

  /// Speech recognition needs the network and couldn't reach it.
  network,

  /// Anything else.
  failed,
}

class VoiceHeard {
  const VoiceHeard.words(String this.text) : error = null;
  const VoiceHeard.failed(VoiceListenError this.error) : text = null;

  final String? text;
  final VoiceListenError? error;
}

/// Speech-to-text with the phone's own recogniser, used when the server has no speech service
/// (see CloudVoiceInputService). The microphone is only open while the user has asked to talk
/// (push-to-talk) — there is no background listening. See docs/voice-assistant.md.
class VoiceInputService {
  VoiceInputService() : _speech = SpeechToText();
  final SpeechToText _speech;
  bool _initialised = false;
  String? _lastError;

  Future<bool> _init() async {
    if (_initialised) return true;
    _initialised = await _speech.initialize(
      onError: (SpeechRecognitionError e) => _lastError = e.errorMsg,
      onStatus: (_) {},
    );
    return _initialised;
  }

  /// Listens for a single utterance and returns its final transcript, or null if speech
  /// recognition is unavailable, times out, or nothing was understood — callers must treat
  /// null as "please try again", never as an error to surface raw.
  Future<String?> listenOnce({required String localeId, Duration timeout = const Duration(seconds: 8)}) async {
    final heard = await listen(localeId: localeId, timeout: timeout);
    return heard.text;
  }

  /// Listens for one utterance. [onSoundLevel] receives the microphone level (roughly
  /// -2..10 dB on Android, 0..1 elsewhere) for the waveform, and [onPartial] the words so far.
  Future<VoiceHeard> listen({
    required String localeId,
    Duration timeout = const Duration(seconds: 8),
    void Function(double level)? onSoundLevel,
    void Function(String words)? onPartial,
  }) async {
    _lastError = null;
    try {
      final available = await _init();
      if (!available) {
        final hasPermission = await _speech.hasPermission;
        return VoiceHeard.failed(hasPermission ? VoiceListenError.unavailable : VoiceListenError.permissionDenied);
      }

      final completer = Completer<String?>();
      await _speech.listen(
        onResult: (result) {
          if (result.finalResult) {
            if (!completer.isCompleted) completer.complete(result.recognizedWords);
          } else {
            onPartial?.call(result.recognizedWords);
          }
        },
        onSoundLevelChange: onSoundLevel,
        listenOptions: SpeechListenOptions(
          localeId: localeId,
          listenMode: ListenMode.confirmation,
          listenFor: timeout,
          pauseFor: const Duration(seconds: 3),
          cancelOnError: true,
          partialResults: onPartial != null,
        ),
      );

      final words = await completer.future.timeout(timeout + const Duration(seconds: 2), onTimeout: () => null);
      await _speech.stop();
      if (words != null && words.trim().isNotEmpty) return VoiceHeard.words(words.trim());
      return VoiceHeard.failed(_errorFrom(_lastError));
    } catch (_) {
      return VoiceHeard.failed(_errorFrom(_lastError));
    }
  }

  static VoiceListenError _errorFrom(String? code) {
    final c = code ?? '';
    if (c.contains('permission') || c.contains('not-allowed') || c.contains('audio-capture')) return VoiceListenError.permissionDenied;
    if (c.contains('network')) return VoiceListenError.network;
    if (c.isEmpty || c.contains('no_match') || c.contains('no-speech') || c.contains('speech_timeout')) return VoiceListenError.noMatch;
    return VoiceListenError.failed;
  }

  /// The user tapped again to say they are done: use what was heard so far.
  Future<void> finish() async {
    try {
      await _speech.stop();
    } catch (_) {}
  }

  /// Stops listening straight away (the user tapped stop or left the screen).
  Future<void> cancel() async {
    try {
      await _speech.cancel();
    } catch (_) {}
  }
}

final voiceInputServiceProvider = Provider<VoiceInputService>((ref) => CloudVoiceInputService(ref.watch(speechApiProvider)));
