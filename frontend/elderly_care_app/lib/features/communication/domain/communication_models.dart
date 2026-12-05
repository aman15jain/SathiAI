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
  });

  final String userId;
  final String name;
  final String role;
  final bool online;
  final int unread;
  final LastMessage? lastMessage;

  bool get isCaregiver => role == 'CAREGIVER';

  ChatContact copyWith({bool? online, int? unread}) => ChatContact(
    userId: userId,
    name: name,
    role: role,
    online: online ?? this.online,
    unread: unread ?? this.unread,
    lastMessage: lastMessage,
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
  );
}

class LastMessage {
  const LastMessage({
    required this.body,
    required this.fromMe,
    required this.createdAt,
  });
  final String body;
  final bool fromMe;
  final DateTime createdAt;

  factory LastMessage.fromJson(Map<String, dynamic> json) => LastMessage(
    body: json['body'] as String,
    fromMe: (json['fromMe'] as bool?) ?? false,
    createdAt: DateTime.parse(json['createdAt'] as String).toLocal(),
  );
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
  );

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
    id: json['id'] as String,
    senderId: json['senderId'] as String,
    recipientId: json['recipientId'] as String,
    body: json['body'] as String,
    createdAt: DateTime.parse(json['createdAt'] as String).toLocal(),
    deliveredAt: _date(json['deliveredAt']),
    readAt: _date(json['readAt']),
  );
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
