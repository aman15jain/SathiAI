import 'package:elderly_care_app/core/services/voice_input_service.dart';
import 'package:elderly_care_app/core/services/voice_output_service.dart';
import 'package:elderly_care_app/features/voice/data/voice_repository.dart';
import 'package:elderly_care_app/features/voice/domain/voice_models.dart';
import 'package:dio/dio.dart';

/// Avoids touching the real speech_to_text platform channel in tests, which has no
/// handler registered — same reasoning as FakeLocationService.
class FakeVoiceInputService extends VoiceInputService {
  String? transcriptToReturn = 'did I take my medicine today';

  /// Heard one after another (then [transcriptToReturn] again), for multi-turn tests.
  final List<String> queue = [];

  /// Why nothing was heard when [transcriptToReturn] is null.
  VoiceListenError errorToReturn = VoiceListenError.noMatch;
  String? lastLocaleId;
  int listenCount = 0;
  int cancelCount = 0;

  @override
  Future<String?> listenOnce({required String localeId, Duration timeout = const Duration(seconds: 8)}) async {
    lastLocaleId = localeId;
    return transcriptToReturn;
  }

  @override
  Future<VoiceHeard> listen({
    required String localeId,
    Duration timeout = const Duration(seconds: 8),
    void Function(double level)? onSoundLevel,
    void Function(String words)? onPartial,
  }) async {
    lastLocaleId = localeId;
    listenCount++;
    onSoundLevel?.call(0.6);
    final words = queue.isNotEmpty ? queue.removeAt(0) : transcriptToReturn;
    return words == null ? VoiceHeard.failed(errorToReturn) : VoiceHeard.words(words);
  }

  @override
  Future<void> cancel() async => cancelCount++;
}

/// Records what it was asked to speak instead of touching the real flutter_tts plugin.
class FakeVoiceOutputService extends VoiceOutputService {
  String? lastSpoken;
  String? lastLanguageCode;
  final List<String> spoken = [];
  int stopCount = 0;

  @override
  Future<void> speak(String text, {required String languageCode}) async {
    lastSpoken = text;
    lastLanguageCode = languageCode;
    spoken.add(text);
  }

  @override
  Future<void> stop() async => stopCount++;
}

class FakeVoiceRepository extends VoiceRepository {
  FakeVoiceRepository() : super(Dio());

  /// Used by the legacy endpoint, and by [command] when no conversational reply is queued.
  VoiceProcessResult resultToReturn = const VoiceProcessResult(type: 'information', response: 'You have taken 1 of 1 medicines today.', language: 'en');

  /// Conversational replies returned one per turn (before falling back to [resultToReturn]).
  final List<AssistantReply> replies = [];
  final List<String> transcripts = [];
  final List<String?> sessionIds = [];
  String? lastTranscript;
  String? lastLanguage;

  @override
  Future<VoiceProcessResult> process(String transcript, {String? language}) async {
    lastTranscript = transcript;
    lastLanguage = language;
    return resultToReturn;
  }

  @override
  Future<AssistantReply> command(String transcript, {String? language, String? sessionId}) async {
    lastTranscript = transcript;
    lastLanguage = language;
    transcripts.add(transcript);
    sessionIds.add(sessionId);
    if (replies.isNotEmpty) return replies.removeAt(0);
    return AssistantReply.fromLegacy(resultToReturn);
  }
}
