import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:record/record.dart';

import 'speech_api.dart';
import 'voice_input_service.dart';

/// Opens the microphone as 16 kHz mono PCM. Behind an interface so tests need no microphone.
class MicStream {
  AudioRecorder? _recorder;

  /// Null when the microphone permission was refused.
  Future<Stream<Uint8List>?> start() async {
    final recorder = _recorder ??= AudioRecorder();
    if (!await recorder.hasPermission()) return null;
    return recorder.startStream(
      const RecordConfig(encoder: AudioEncoder.pcm16bits, sampleRate: 16000, numChannels: 1, echoCancel: true, noiseSuppress: true),
    );
  }

  Future<void> stop() async {
    await _recorder?.stop();
  }
}

/// Speech-to-text by Sarvam AI through our backend, which understands Hindi, English and a mix
/// of the two. The clip stays in memory, is sent once and never written to the phone. Falls back
/// to the phone's own recogniser when the server has no speech service.
///
/// Listening ends by itself after a pause, when [finish] is called (tap again), or after 25 s.
class CloudVoiceInputService extends VoiceInputService {
  CloudVoiceInputService(this._api, {MicStream? mic}) : _mic = mic ?? MicStream();

  final SpeechApi _api;
  final MicStream _mic;

  static const _bytesPerSecond = 32000;
  static const _maxBytes = 25 * _bytesPerSecond;

  /// How long to wait for someone to start speaking, and the pause that ends a sentence.
  static const _startWithinBytes = 7 * _bytesPerSecond;
  static const _endPauseBytes = 1.5 * _bytesPerSecond;

  /// Completes with true to send what was recorded, false to throw it away.
  Completer<bool>? _done;
  bool _cancelled = false;

  @override
  Future<VoiceHeard> listen({
    required String localeId,
    Duration timeout = const Duration(seconds: 8),
    void Function(double level)? onSoundLevel,
    void Function(String words)? onPartial,
  }) async {
    _cancelled = false;
    if (!await _api.canTranscribe()) {
      if (_cancelled) return const VoiceHeard.failed(VoiceListenError.noMatch);
      return super.listen(localeId: localeId, timeout: timeout, onSoundLevel: onSoundLevel, onPartial: onPartial);
    }
    if (_cancelled) return const VoiceHeard.failed(VoiceListenError.noMatch);

    final done = _done = Completer<bool>();
    void end(bool send) {
      if (!done.isCompleted) done.complete(send);
    }

    final audio = BytesBuilder(copy: false);
    StreamSubscription<Uint8List>? subscription;
    try {
      final stream = await _mic.start();
      if (stream == null) return const VoiceHeard.failed(VoiceListenError.permissionDenied);
      var quietest = 0.0;
      var heardSpeech = false;
      var quietBytes = 0;
      subscription = stream.listen(
        (chunk) {
          if (done.isCompleted) return;
          audio.add(chunk);
          final db = _decibels(chunk);
          onSoundLevel?.call(((db + 50) / 45).clamp(0.0, 1.0));
          quietest = math.min(quietest, db);
          // Louder than this room's own background noise.
          if (db > math.max(quietest + 9, -48)) {
            heardSpeech = true;
            quietBytes = 0;
          } else {
            quietBytes += chunk.length;
          }
          if (heardSpeech && quietBytes >= _endPauseBytes) end(true);
          if (!heardSpeech && audio.length >= _startWithinBytes) end(false);
          if (audio.length >= _maxBytes) end(true);
        },
        onError: (Object _) => end(false),
        onDone: () => end(heardSpeech),
      );
      final send = await done.future;
      await subscription.cancel();
      subscription = null;
      await _mic.stop();
      if (!send || audio.isEmpty) return const VoiceHeard.failed(VoiceListenError.noMatch);

      final words = await _api.transcribe(wavFile(audio.takeBytes()), language: localeId.startsWith('hi') ? 'hi' : 'en');
      return words.isEmpty ? const VoiceHeard.failed(VoiceListenError.noMatch) : VoiceHeard.words(words);
    } catch (_) {
      // The next tap uses the phone's own recogniser.
      _api.pause();
      return const VoiceHeard.failed(VoiceListenError.failed);
    } finally {
      unawaited(subscription?.cancel());
      if (identical(_done, done)) _done = null;
      if (!done.isCompleted) await _mic.stop().catchError((Object _) {});
    }
  }

  @override
  Future<void> finish() async {
    final done = _done;
    if (done == null) return super.finish();
    if (!done.isCompleted) done.complete(true);
  }

  @override
  Future<void> cancel() async {
    _cancelled = true;
    final done = _done;
    if (done != null && !done.isCompleted) done.complete(false);
    await super.cancel();
  }

  static double _decibels(Uint8List pcm) {
    final data = ByteData.sublistView(pcm);
    final samples = pcm.length ~/ 2;
    if (samples == 0) return -60;
    var sum = 0.0;
    for (var i = 0; i < samples; i++) {
      final v = data.getInt16(i * 2, Endian.little) / 32768;
      sum += v * v;
    }
    final rms = math.sqrt(sum / samples);
    return rms < 0.001 ? -60 : 20 * math.log(rms) / math.ln10;
  }
}

/// Wraps 16 kHz mono 16-bit PCM in a WAV header.
Uint8List wavFile(Uint8List pcm) {
  const rate = 16000;
  final header = ByteData(44);
  void ascii(int at, String s) {
    for (var i = 0; i < s.length; i++) {
      header.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  ascii(0, 'RIFF');
  header.setUint32(4, 36 + pcm.length, Endian.little);
  ascii(8, 'WAVEfmt ');
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little);
  header.setUint16(22, 1, Endian.little);
  header.setUint32(24, rate, Endian.little);
  header.setUint32(28, rate * 2, Endian.little);
  header.setUint16(32, 2, Endian.little);
  header.setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  header.setUint32(40, pcm.length, Endian.little);
  return (BytesBuilder()
        ..add(header.buffer.asUint8List())
        ..add(pcm))
      .toBytes();
}
