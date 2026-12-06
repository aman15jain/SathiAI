/// The legacy one-shot action (POST /api/voice/process). Kept so older callers and tests
/// keep working; the conversational assistant uses [AssistantAction].
class VoiceAction {
  const VoiceAction({required this.type, this.contactId, this.contactName, this.phone});

  final String type;
  final String? contactId;
  final String? contactName;
  final String? phone;

  factory VoiceAction.fromJson(Map<String, dynamic> json) => VoiceAction(
    type: json['type'] as String,
    contactId: json['contactId'] as String?,
    contactName: json['contactName'] as String?,
    phone: json['phone'] as String?,
  );
}

class VoiceProcessResult {
  const VoiceProcessResult({required this.type, required this.response, required this.language, this.action});

  final String type;
  final String response;
  final String language;
  final VoiceAction? action;

  factory VoiceProcessResult.fromJson(Map<String, dynamic> json) => VoiceProcessResult(
    type: json['type'] as String,
    response: json['response'] as String,
    language: json['language'] as String,
    action: json['action'] == null ? null : VoiceAction.fromJson(json['action'] as Map<String, dynamic>),
  );
}

/// What the app may do after a voice reply (POST /api/voice/command). The backend decides
/// and authorises every action; the app only executes the allow-listed types in
/// VoiceActionExecutor and ignores anything else. None of these ever changes a medicine,
/// and TRIGGER_SOS only opens the SOS confirmation screen.
class AssistantAction {
  const AssistantAction({
    required this.type,
    this.screen,
    this.params = const {},
    this.contactId,
    this.contactName,
    this.phone,
    this.userId,
    this.name,
    this.media,
    this.preferredLanguage,
  });

  final String type;
  final String? screen;
  final Map<String, String> params;
  final String? contactId;
  final String? contactName;
  final String? phone;
  final String? userId;
  final String? name;
  final String? media;
  final String? preferredLanguage;

  bool get isVideo => media == 'VIDEO';

  factory AssistantAction.fromJson(Map<String, dynamic> json) => AssistantAction(
    type: json['type'] as String,
    screen: json['screen'] as String?,
    params: {
      for (final e in ((json['params'] as Map<String, dynamic>?) ?? const {}).entries)
        if (e.value is String) e.key: e.value as String,
    },
    contactId: json['contactId'] as String?,
    contactName: json['contactName'] as String?,
    phone: json['phone'] as String?,
    userId: json['userId'] as String?,
    name: json['name'] as String?,
    media: json['media'] as String?,
    preferredLanguage: json['preferredLanguage'] as String?,
  );

  factory AssistantAction.fromLegacy(VoiceAction a) =>
      AssistantAction(type: a.type, contactId: a.contactId, contactName: a.contactName, phone: a.phone);
}

/// One turn of the conversational voice assistant.
class AssistantReply {
  const AssistantReply({
    required this.response,
    this.speech,
    this.sessionId,
    this.category = 'UNKNOWN',
    this.type = 'information',
    this.language = 'en',
    this.style = 'en',
    this.action,
    this.expectsReply = false,
    this.awaiting,
    this.options = const [],
    this.refresh = const [],
  });

  final String? sessionId;
  final String category;

  /// information | action | confirmation | question
  final String type;
  final String response;

  /// What to read aloud when it differs from [response] (an answer without its source line).
  final String? speech;

  /// Speech language for TTS: 'hi' or 'en'.
  final String language;

  /// en | hi | hinglish — how the user spoke.
  final String style;
  final AssistantAction? action;

  /// The assistant asked something and is waiting for the answer.
  final bool expectsReply;

  /// CONFIRMATION | CHOICE | TEXT, or null.
  final String? awaiting;
  final List<String> options;

  /// App data that changed and should be reloaded: doses, messages, profile.
  final List<String> refresh;

  bool get awaitingConfirmation => awaiting == 'CONFIRMATION';

  factory AssistantReply.fromJson(Map<String, dynamic> json) => AssistantReply(
    sessionId: json['sessionId'] as String?,
    category: (json['category'] as String?) ?? 'UNKNOWN',
    type: (json['type'] as String?) ?? 'information',
    response: json['response'] as String,
    speech: json['speech'] as String?,
    language: (json['language'] as String?) ?? 'en',
    style: (json['style'] as String?) ?? 'en',
    action: json['action'] == null ? null : AssistantAction.fromJson(json['action'] as Map<String, dynamic>),
    expectsReply: (json['expectsReply'] as bool?) ?? false,
    awaiting: json['awaiting'] as String?,
    options: ((json['options'] as List<dynamic>?) ?? const []).whereType<String>().toList(),
    refresh: ((json['refresh'] as List<dynamic>?) ?? const []).whereType<String>().toList(),
  );

  factory AssistantReply.fromLegacy(VoiceProcessResult r) => AssistantReply(
    type: r.type,
    response: r.response,
    language: r.language,
    style: r.language,
    action: r.action == null ? null : AssistantAction.fromLegacy(r.action!),
  );
}
