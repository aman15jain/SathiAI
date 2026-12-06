import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';

import 'cloud_voice_output_service.dart';
import 'speech_api.dart';

/// Speaks the voice assistant's response aloud with the phone's own voice, used when the server
/// has no speech service (see CloudVoiceOutputService). Failing to speak must never
/// block the response text from showing on screen — see docs/architecture.md: touch
/// fallback is always available for every voice feature.
class VoiceOutputService {
  VoiceOutputService() : _tts = FlutterTts();
  final FlutterTts _tts;
  bool _configured = false;

  /// Speaks [text] and completes when speaking has finished (or was stopped), so the
  /// screen can show the "speaking" state and then listen for a follow-up.
  Future<void> speak(String text, {required String languageCode}) async {
    try {
      if (!_configured) {
        await _tts.awaitSpeakCompletion(true);
        _configured = true;
      }
      await _tts.stop();
      await _tts.setLanguage(languageCode);
      // Normal speed is 1.0 in a browser and 0.5 on a phone.
      await _tts.setSpeechRate(kIsWeb ? 1.0 : 0.5);
      await _tts.speak(text);
    } catch (_) {
      // Ignored: the response is already shown as text regardless of whether TTS works.
    }
  }

  /// Stops speaking immediately (the user interrupted or said "stop").
  Future<void> stop() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }
}

final voiceOutputServiceProvider = Provider<VoiceOutputService>((ref) => CloudVoiceOutputService(ref.watch(speechApiProvider)));
