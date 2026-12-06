/// A family member the user may call or message: only people with an ACCEPTED family link
/// are ever returned by the backend.
class ChatContact {
  const ChatContact({
    required this.userId,
    required this.name,
    required this.role,
    this.online = false,
    this.unread = 0,
    this.lastMessage,
    this.photoUpdatedAt,
  });

  final String userId;
  final String name;
  final String role;
  final bool online;
  final int unread;
  final LastMessage? lastMessage;

  /// When their profile photo last changed; null when they have none (show initials).
  final DateTime? photoUpdatedAt;

  bool get isCaregiver => role == 'CAREGIVER';

  ChatContact copyWith({bool? online, int? unread}) => ChatContact(
    userId: userId,
    name: name,
    role: role,
    online: online ?? this.online,
    unread: unread ?? this.unread,
    lastMessage: lastMessage,
    photoUpdatedAt: photoUpdatedAt,
  );

  factory ChatContact.fromJson(Map<String, dynamic> json) => ChatContact(
    userId: json['userId'] as String,
    name: json['name'] as String,
    role: json['role'] as String,
    online: (json['online'] as bool?) ?? false,
    unread: (json['unread'] as num?)?.toInt() ?? 0,
    lastMessage: json['lastMessage'] == null
        ? null
        : LastMessage.fromJson(json['lastMessage'] as Map<String, dynamic>),
    photoUpdatedAt: _date(json['photoUpdatedAt']),
  );
}

class LastMessage {
  const LastMessage({
    required this.body,
    required this.fromMe,
    required this.createdAt,
    this.kind = MessageKind.text,
  });
  final String body;
  final bool fromMe;
  final DateTime createdAt;
  final MessageKind kind;

  factory LastMessage.fromJson(Map<String, dynamic> json) => LastMessage(
    body: json['body'] as String,
    fromMe: (json['fromMe'] as bool?) ?? false,
    createdAt: DateTime.parse(json['createdAt'] as String).toLocal(),
    kind: messageKindFrom(json['kind'] as String?),
  );
}

/// What a message carries. Everything except [text] and [card] has an attachment.
enum MessageKind { text, image, video, file, voice, card }

MessageKind messageKindFrom(String? v) => switch (v) {
  'IMAGE' => MessageKind.image,
  'VIDEO' => MessageKind.video,
  'FILE' => MessageKind.file,
  'VOICE' => MessageKind.voice,
  'CARD' => MessageKind.card,
  _ => MessageKind.text,
};

String messageKindName(MessageKind k) => switch (k) {
  MessageKind.image => 'IMAGE',
  MessageKind.video => 'VIDEO',
  MessageKind.file => 'FILE',
  MessageKind.voice => 'VOICE',
  MessageKind.card => 'CARD',
  MessageKind.text => 'TEXT',
};

/// A photo, video, voice note or file. [url] is a short-lived download link signed for
/// this user only (relative to the API base); reopening the chat gives a fresh one.
class MessageAttachment {
  const MessageAttachment({
    required this.id,
    required this.mimeType,
    required this.fileName,
    required this.sizeBytes,
    required this.url,
    this.durationMs,
    this.urlExpiresAt,
  });

  final String id;
  final String mimeType;
  final String fileName;
  final int sizeBytes;
  final int? durationMs;
  final String url;
  final DateTime? urlExpiresAt;

  factory MessageAttachment.fromJson(Map<String, dynamic> json) =>
      MessageAttachment(
        id: json['id'] as String,
        mimeType: json['mimeType'] as String,
        fileName: json['fileName'] as String,
        sizeBytes: (json['sizeBytes'] as num).toInt(),
        durationMs: (json['durationMs'] as num?)?.toInt(),
        url: json['url'] as String,
        urlExpiresAt: _date(json['urlExpiresAt']),
      );
}

/// The kinds of smart card. SathiAI has no appointments, bookings or payments, so there
/// are no cards for those.
enum CardType { medicationReminder, safetyAlert, healthUpdate }

CardType? cardTypeFrom(String? v) => switch (v) {
  'MEDICATION_REMINDER' => CardType.medicationReminder,
  'SAFETY_ALERT' => CardType.safetyAlert,
  'HEALTH_UPDATE' => CardType.healthUpdate,
  _ => null,
};

String cardTypeName(CardType t) => switch (t) {
  CardType.medicationReminder => 'MEDICATION_REMINDER',
  CardType.safetyAlert => 'SAFETY_ALERT',
  CardType.healthUpdate => 'HEALTH_UPDATE',
};

/// A card message only points at a record; its content is fetched live ([ResolvedCard]).
class MessageCardRef {
  const MessageCardRef({required this.type, required this.refId});
  final CardType type;
  final String refId;
}

class DoseCardData {
  const DoseCardData({
    required this.id,
    required this.medicineName,
    required this.dosage,
    required this.scheduledFor,
    required this.status,
  });
  final String id;
  final String medicineName;
  final String dosage;
  final DateTime scheduledFor;

  /// SCHEDULED | REMINDED | TAKEN | SKIPPED | MISSED
  final String status;

  factory DoseCardData.fromJson(Map<String, dynamic> json) => DoseCardData(
    id: json['id'] as String,
    medicineName: json['medicineName'] as String,
    dosage: (json['dosage'] as String?) ?? '',
    scheduledFor: DateTime.parse(json['scheduledFor'] as String).toLocal(),
    status: json['status'] as String,
  );
}

class ConcernCardData {
  const ConcernCardData({
    required this.id,
    required this.title,
    required this.detail,
    required this.severity,
    required this.status,
  });
  final String id;
  final String title;
  final String detail;

  /// INFO | WARNING | URGENT
  final String severity;

  /// OPEN | ACKNOWLEDGED | RESOLVED …
  final String status;

  factory ConcernCardData.fromJson(Map<String, dynamic> json) =>
      ConcernCardData(
        id: json['id'] as String,
        title: json['title'] as String,
        detail: (json['detail'] as String?) ?? '',
        severity: json['severity'] as String,
        status: json['status'] as String,
      );
}

class HealthCardData {
  const HealthCardData({
    this.steps,
    this.heartRateAvg,
    this.heartRateMin,
    this.heartRateMax,
    this.sleepMinutes,
    this.lastSyncAt,
    this.demoLabel,
  });
  final int? steps;
  final int? heartRateAvg;
  final int? heartRateMin;
  final int? heartRateMax;
  final int? sleepMinutes;
  final DateTime? lastSyncAt;

  /// Set when the server shows synthetic demo data; always displayed with it.
  final String? demoLabel;

  factory HealthCardData.fromJson(Map<String, dynamic> json) {
    final hr = json['heartRate'] as Map<String, dynamic>?;
    return HealthCardData(
      steps: (json['steps'] as num?)?.round(),
      heartRateAvg: (hr?['avg'] as num?)?.round(),
      heartRateMin: (hr?['min'] as num?)?.round(),
      heartRateMax: (hr?['max'] as num?)?.round(),
      sleepMinutes: (json['sleepMinutes'] as num?)?.round(),
      lastSyncAt: _date(json['lastSyncAt']),
      demoLabel: json['demoLabel'] as String?,
    );
  }
}

/// Why a card can't be shown: the record is gone, the elder stopped sharing, or no data.
enum CardUnavailable { notFound, notShared, noData }

/// A card's live content as this user may see it now.
class ResolvedCard {
  const ResolvedCard({
    required this.type,
    this.dose,
    this.concern,
    this.health,
    this.unavailable,
  });
  final CardType type;
  final DoseCardData? dose;
  final ConcernCardData? concern;
  final HealthCardData? health;
  final CardUnavailable? unavailable;

  factory ResolvedCard.fromJson(Map<String, dynamic> json) {
    final type = cardTypeFrom(json['type'] as String?) ?? CardType.healthUpdate;
    if (json['available'] != true) {
      return ResolvedCard(
        type: type,
        unavailable: switch (json['reason']) {
          'NOT_SHARED' => CardUnavailable.notShared,
          'NO_DATA' => CardUnavailable.noData,
          _ => CardUnavailable.notFound,
        },
      );
    }
    return ResolvedCard(
      type: type,
      dose: json['dose'] == null
          ? null
          : DoseCardData.fromJson(json['dose'] as Map<String, dynamic>),
      concern: json['concern'] == null
          ? null
          : ConcernCardData.fromJson(json['concern'] as Map<String, dynamic>),
      health: json['health'] == null
          ? null
          : HealthCardData.fromJson(json['health'] as Map<String, dynamic>),
    );
  }
}

/// What can be shared as a card in one conversation (always about that pair's elder).
class CardOptions {
  const CardOptions({
    this.doses = const [],
    this.concerns = const [],
    this.healthAvailable = false,
    this.healthUnavailable,
  });
  final List<DoseCardData> doses;
  final List<ConcernCardData> concerns;
  final bool healthAvailable;
  final CardUnavailable? healthUnavailable;

  bool get isEmpty => doses.isEmpty && concerns.isEmpty && !healthAvailable;

  factory CardOptions.fromJson(Map<String, dynamic> json) {
    final health = (json['health'] as Map<String, dynamic>?) ?? const {};
    return CardOptions(
      doses: [
        for (final d in (json['doses'] as List<dynamic>? ?? const []))
          DoseCardData.fromJson(d as Map<String, dynamic>),
      ],
      concerns: [
        for (final c in (json['concerns'] as List<dynamic>? ?? const []))
          ConcernCardData.fromJson(c as Map<String, dynamic>),
      ],
      healthAvailable: health['available'] == true,
      healthUnavailable: switch (health['reason']) {
        'NOT_SHARED' => CardUnavailable.notShared,
        'NO_DATA' => CardUnavailable.noData,
        _ => null,
      },
    );
  }
}

/// A message found by search, with who the conversation is with.
class MessageSearchHit {
  const MessageSearchHit({
    required this.message,
    required this.peerId,
    required this.peerName,
  });
  final ChatMessage message;
  final String peerId;
  final String peerName;
}

class SearchResults {
  const SearchResults({this.contacts = const [], this.messages = const []});
  final List<ChatContact> contacts;
  final List<MessageSearchHit> messages;
  bool get isEmpty => contacts.isEmpty && messages.isEmpty;
}

enum MessageStatus { sending, sent, delivered, read, failed }

class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.senderId,
    required this.recipientId,
    required this.body,
    required this.createdAt,
    this.deliveredAt,
    this.readAt,
    this.pending = false,
    this.failed = false,
    this.kind = MessageKind.text,
    this.attachment,
    this.card,
  });

  final String id;
  final String senderId;
  final String recipientId;
  final String body;
  final DateTime createdAt;
  final DateTime? deliveredAt;
  final DateTime? readAt;

  /// Shown immediately while the server hasn't confirmed it yet.
  final bool pending;
  final bool failed;
  final MessageKind kind;
  final MessageAttachment? attachment;
  final MessageCardRef? card;

  MessageStatus get status {
    if (failed) return MessageStatus.failed;
    if (pending) return MessageStatus.sending;
    if (readAt != null) return MessageStatus.read;
    if (deliveredAt != null) return MessageStatus.delivered;
    return MessageStatus.sent;
  }

  ChatMessage copyWith({
    DateTime? deliveredAt,
    DateTime? readAt,
    bool? failed,
  }) => ChatMessage(
    id: id,
    senderId: senderId,
    recipientId: recipientId,
    body: body,
    createdAt: createdAt,
    deliveredAt: deliveredAt ?? this.deliveredAt,
    readAt: readAt ?? this.readAt,
    pending: pending,
    failed: failed ?? this.failed,
    kind: kind,
    attachment: attachment,
    card: card,
  );

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
    id: json['id'] as String,
    senderId: json['senderId'] as String,
    recipientId: json['recipientId'] as String,
    body: json['body'] as String,
    createdAt: DateTime.parse(json['createdAt'] as String).toLocal(),
    deliveredAt: _date(json['deliveredAt']),
    readAt: _date(json['readAt']),
    kind: messageKindFrom(json['kind'] as String?),
    attachment: json['attachment'] == null
        ? null
        : MessageAttachment.fromJson(
            json['attachment'] as Map<String, dynamic>,
          ),
    card: _cardRef(json['card']),
  );
}

MessageCardRef? _cardRef(Object? v) {
  if (v is! Map) return null;
  final type = cardTypeFrom(v['type'] as String?);
  final ref = v['refId'] as String?;
  return type == null || ref == null
      ? null
      : MessageCardRef(type: type, refId: ref);
}

DateTime? _date(Object? v) => v is String ? DateTime.parse(v).toLocal() : null;

enum CallMedia { audio, video }

CallMedia callMediaFrom(String? v) =>
    v == 'VIDEO' ? CallMedia.video : CallMedia.audio;
String callMediaName(CallMedia m) => m == CallMedia.video ? 'VIDEO' : 'AUDIO';

/// A call's metadata (no audio or video is ever stored).
class CallInfo {
  const CallInfo({
    required this.id,
    required this.callerId,
    required this.calleeId,
    required this.media,
    required this.status,
    required this.createdAt,
    this.endReason,
    this.answeredAt,
    this.endedAt,
    this.durationSeconds,
  });

  final String id;
  final String callerId;
  final String calleeId;
  final CallMedia media;

  /// RINGING | ONGOING | ENDED | MISSED | REJECTED | CANCELLED | FAILED
  final String status;
  final DateTime createdAt;
  final String? endReason;
  final DateTime? answeredAt;
  final DateTime? endedAt;
  final int? durationSeconds;

  bool get isOpen => status == 'RINGING' || status == 'ONGOING';

  factory CallInfo.fromJson(Map<String, dynamic> json) => CallInfo(
    id: json['id'] as String,
    callerId: json['callerId'] as String,
    calleeId: json['calleeId'] as String,
    media: callMediaFrom(json['media'] as String?),
    status: json['status'] as String,
    createdAt: DateTime.parse(json['createdAt'] as String).toLocal(),
    endReason: json['endReason'] as String?,
    answeredAt: _date(json['answeredAt']),
    endedAt: _date(json['endedAt']),
    durationSeconds: (json['durationSeconds'] as num?)?.toInt(),
  );
}

class CallHistoryEntry {
  const CallHistoryEntry({
    required this.call,
    required this.incoming,
    required this.otherUserId,
    required this.otherName,
    required this.missed,
  });

  final CallInfo call;
  final bool incoming;
  final String otherUserId;
  final String otherName;
  final bool missed;

  factory CallHistoryEntry.fromJson(Map<String, dynamic> json) =>
      CallHistoryEntry(
        call: CallInfo.fromJson(json),
        incoming: json['direction'] == 'INCOMING',
        otherUserId: json['otherUserId'] as String,
        otherName: json['otherName'] as String,
        missed: (json['missed'] as bool?) ?? false,
      );
}

class UnreadCounts {
  const UnreadCounts({this.total = 0, this.byUser = const {}});
  final int total;
  final Map<String, int> byUser;

  factory UnreadCounts.fromJson(Map<String, dynamic> json) => UnreadCounts(
    total: (json['total'] as num?)?.toInt() ?? 0,
    byUser: {
      for (final e
          in ((json['byUser'] as Map<String, dynamic>?) ?? const {}).entries)
        e.key: (e.value as num).toInt(),
    },
  );
}

/// "1:05" / "12:30" / "1:02:03".
String formatCallDuration(int seconds) {
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = (seconds % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
}
