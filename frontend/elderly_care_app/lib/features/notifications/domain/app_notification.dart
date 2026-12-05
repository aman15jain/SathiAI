enum AppNotificationType { missedDose, emergencySos, medicationSafety }

AppNotificationType _typeFromString(String value) => switch (value) {
  'EMERGENCY_SOS' => AppNotificationType.emergencySos,
  'MEDICATION_SAFETY' => AppNotificationType.medicationSafety,
  _ => AppNotificationType.missedDose,
};

class AppNotification {
  const AppNotification({required this.id, required this.type, required this.title, required this.body, required this.createdAt, this.readAt, this.elderId});

  final String id;
  final AppNotificationType type;
  final String title;
  final String body;
  final DateTime createdAt;
  final DateTime? readAt;

  /// The elder a notification is about (from its data payload), when the backend included one.
  final String? elderId;

  bool get isUnread => readAt == null;

  factory AppNotification.fromJson(Map<String, dynamic> json) => AppNotification(
    id: json['id'] as String,
    type: _typeFromString(json['type'] as String),
    title: json['title'] as String,
    body: json['body'] as String,
    createdAt: DateTime.parse(json['createdAt'] as String),
    readAt: json['readAt'] != null ? DateTime.parse(json['readAt'] as String) : null,
    elderId: (json['data'] is Map) ? (json['data'] as Map)['elderId'] as String? : null,
  );
}
