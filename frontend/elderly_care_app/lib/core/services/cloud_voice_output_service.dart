import 'dart:async';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';

import 'speech_api.dart';
import 'voice_output_service.dart';

/// Plays one clip. Behind an interface so tests need no audio device.
class ClipPlayer {
  AudioPlayer? _player;
  Completer<void>? _playing;

  /// Completes when the clip has finished or was stopped.
  Future<void> play(Uint8List mp3) async {
    final player = _player ??= AudioPlayer();
    final playing = _playing = Completer<void>();
    final finished = player.onPlayerComplete.listen((_) {
      if (!playing.isCompleted) playing.complete();
    });
    try {
      await player.play(BytesSource(mp3, mimeType: 'audio/mpeg'));
      // A reply is at most a couple of minutes; never leave the screen stuck on "Speaking".
      await playing.future.timeout(const Duration(minutes: 4), onTimeout: () {});
    } finally {
      await finished.cancel();
    }
  }

  Future<void> stop() async {
    final playing = _playing;
    if (playing != null && !playing.isCompleted) playing.complete();
    await _player?.stop();
  }
}

/// Speaks replies with a natural Sarvam AI voice through our backend, or with the phone's own
/// voice when that isn't available. Never throws: the reply is always on screen as text.
class CloudVoiceOutputService extends VoiceOutputService {
  CloudVoiceOutputService(this._api, {ClipPlayer? player}) : _player = player ?? ClipPlayer();

  final SpeechApi _api;
  final ClipPlayer _player;
  static const _maxChars = 2400;

  /// Bumped by every speak and stop, so audio that arrives late is never played.
  int _turn = 0;

  @override
  Future<void> speak(String text, {required String languageCode}) async {
    await stop();
    final turn = _turn;
    try {
      if (text.trim().isNotEmpty && text.length <= _maxChars && await _api.canSpeak()) {
        if (turn != _turn) return;
        final audio = await _api.speak(text, language: languageCode.startsWith('hi') ? 'hi' : 'en');
        if (turn != _turn) return;
        if (audio.isNotEmpty) {
          await _player.play(audio);
          return;
        }
      }
    } catch (_) {
      _api.pause();
    }
    if (turn != _turn) return;
    await super.speak(text, languageCode: languageCode);
  }

  @override
  Future<void> stop() async {
    _turn++;
    try {
      await _player.stop();
    } catch (_) {}
    await super.stop();
  }
}
