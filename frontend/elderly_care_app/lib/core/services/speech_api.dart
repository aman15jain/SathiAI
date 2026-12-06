import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../network/api_client.dart';

/// Server speech (Sarvam AI) through our own backend, which holds the key. When it isn't
/// configured or has just failed, callers use the phone's own speech engines instead.
class SpeechApi {
  SpeechApi(this._dio, {DateTime Function()? now}) : _now = now ?? DateTime.now;
  final Dio _dio;
  final DateTime Function() _now;

  static const _recheckWhenOn = Duration(minutes: 5);
  static const _recheckWhenOff = Duration(minutes: 1);

  bool _listen = false;
  bool _speak = false;
  DateTime? _checkAgainAt;

  Future<void> _refresh() async {
    final until = _checkAgainAt;
    if (until != null && _now().isBefore(until)) return;
    try {
      final res = await _dio
          .get<Map<String, dynamic>>('/api/voice/speech-status')
          // Never keep someone waiting at the microphone for this.
          .timeout(const Duration(seconds: 4));
      _listen = res.data?['speechToText'] == true;
      _speak = res.data?['textToSpeech'] == true;
    } catch (_) {
      _listen = _speak = false;
    }
    _checkAgainAt = _now().add(_listen || _speak ? _recheckWhenOn : _recheckWhenOff);
  }

  Future<bool> canTranscribe() async {
    await _refresh();
    return _listen;
  }

  Future<bool> canSpeak() async {
    await _refresh();
    return _speak;
  }

  /// After a failure, use the phone's engines for a minute before trying the server again.
  void pause() {
    _listen = _speak = false;
    _checkAgainAt = _now().add(_recheckWhenOff);
  }

  /// [language] is 'en' or 'hi'. Returns the words heard ('' when nothing was understood).
  Future<String> transcribe(Uint8List wav, {required String language}) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/voice/transcribe',
      queryParameters: {'language': language},
      data: Stream.value(wav),
      options: Options(
        contentType: 'audio/wav',
        headers: {Headers.contentLengthHeader: wav.length},
        sendTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 25),
      ),
    );
    return (res.data?['transcript'] as String? ?? '').trim();
  }

  /// MP3 audio of [text].
  Future<Uint8List> speak(String text, {required String language}) async {
    final res = await _dio.post<List<int>>(
      '/api/voice/speak',
      data: {'text': text, 'language': language},
      options: Options(responseType: ResponseType.bytes, receiveTimeout: const Duration(seconds: 20)),
    );
    return Uint8List.fromList(res.data ?? const []);
  }
}

final speechApiProvider = Provider<SpeechApi>((ref) => SpeechApi(ref.watch(dioProvider)));
