import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:elderly_care_app/core/services/cloud_voice_input_service.dart';
import 'package:elderly_care_app/core/services/cloud_voice_output_service.dart';
import 'package:elderly_care_app/core/services/speech_api.dart';
import 'package:elderly_care_app/core/services/voice_input_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _Api extends SpeechApi {
  _Api() : super(Dio());
  Uint8List? sent;
  String? language;
  bool fail = false;
  int pauses = 0;
  Completer<Uint8List>? audio;

  @override
  Future<bool> canTranscribe() async => true;
  @override
  Future<bool> canSpeak() async => true;
  @override
  void pause() => pauses++;
  @override
  Future<String> transcribe(Uint8List wav, {required String language}) async {
    if (fail) throw Exception('down');
    sent = wav;
    this.language = language;
    return 'मेरी medicines बताओ';
  }

  @override
  Future<Uint8List> speak(String text, {required String language}) => audio?.future ?? Future.value(Uint8List.fromList([1]));
}

class _Mic extends MicStream {
  _Mic({this.allowed = true});
  final bool allowed;
  final controller = StreamController<Uint8List>();
  int stops = 0;

  @override
  Future<Stream<Uint8List>?> start() async => allowed ? controller.stream : null;
  @override
  Future<void> stop() async => stops++;

  /// One second of 16 kHz PCM at a constant level.
  void second(int amplitude) {
    final data = ByteData(32000);
    for (var i = 0; i < 16000; i++) {
      data.setInt16(i * 2, i.isEven ? amplitude : -amplitude, Endian.little);
    }
    controller.add(data.buffer.asUint8List());
  }
}

class _Player extends ClipPlayer {
  int played = 0;
  @override
  Future<void> play(Uint8List mp3) async => played++;
  @override
  Future<void> stop() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('sends the clip as WAV after the speaker pauses', () async {
    final api = _Api();
    final mic = _Mic();
    final levels = <double>[];
    final heard = CloudVoiceInputService(api, mic: mic).listen(localeId: 'hi_IN', onSoundLevel: levels.add);
    await pumpEventQueue();
    mic
      ..second(10)
      ..second(9000)
      ..second(10)
      ..second(10);
    expect((await heard).text, 'मेरी medicines बताओ');
    expect(api.language, 'hi');
    expect(String.fromCharCodes(api.sent!.sublist(0, 4)), 'RIFF');
    expect(api.sent!.length, 44 + 4 * 32000);
    expect(levels[1], greaterThan(levels[0]));
    expect(mic.stops, 1);
  });

  test('silence is never uploaded', () async {
    final api = _Api();
    final mic = _Mic();
    final heard = CloudVoiceInputService(api, mic: mic).listen(localeId: 'en_IN');
    await pumpEventQueue();
    for (var i = 0; i < 7; i++) {
      mic.second(10);
    }
    expect((await heard).error, VoiceListenError.noMatch);
    expect(api.sent, isNull);
  });

  test('tapping again sends at once; cancelling sends nothing', () async {
    final api = _Api();
    var mic = _Mic();
    var service = CloudVoiceInputService(api, mic: mic);
    var heard = service.listen(localeId: 'en_IN');
    await pumpEventQueue();
    mic.second(9000);
    await pumpEventQueue();
    await service.finish();
    expect((await heard).text, isNotNull);

    api.sent = null;
    mic = _Mic();
    service = CloudVoiceInputService(api, mic: mic);
    heard = service.listen(localeId: 'en_IN');
    await pumpEventQueue();
    mic.second(9000);
    await pumpEventQueue();
    await service.cancel();
    expect((await heard).text, isNull);
    expect(api.sent, isNull);
    expect(mic.stops, 1);
  });

  test('reports a refused microphone, and pauses the server after a failure', () async {
    final api = _Api()..fail = true;
    expect((await CloudVoiceInputService(api, mic: _Mic(allowed: false)).listen(localeId: 'en_IN')).error, VoiceListenError.permissionDenied);
    final mic = _Mic();
    final service = CloudVoiceInputService(api, mic: mic);
    final heard = service.listen(localeId: 'en_IN');
    await pumpEventQueue();
    mic.second(9000);
    await pumpEventQueue();
    await service.finish();
    expect((await heard).error, VoiceListenError.failed);
    expect(api.pauses, 1);
  });

  test('a reply interrupted while its audio loads is never played', () async {
    final api = _Api()..audio = Completer();
    final player = _Player();
    final service = CloudVoiceOutputService(api, player: player);
    final speaking = service.speak('Namaste', languageCode: 'hi-IN');
    await pumpEventQueue();
    await service.stop();
    api.audio!.complete(Uint8List.fromList([1]));
    await speaking;
    expect(player.played, 0);

    api.audio = null;
    await service.speak('Namaste', languageCode: 'hi-IN');
    expect(player.played, 1);
  });
}
