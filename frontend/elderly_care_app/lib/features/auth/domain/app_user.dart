enum AppRole { elder, caregiver, admin }

AppRole appRoleFromString(String value) {
  switch (value) {
    case 'ELDER':
      return AppRole.elder;
    case 'CAREGIVER':
      return AppRole.caregiver;
    default:
      return AppRole.admin;
  }
}

String appRoleToApiString(AppRole role) {
  switch (role) {
    case AppRole.elder:
      return 'ELDER';
    case AppRole.caregiver:
      return 'CAREGIVER';
    case AppRole.admin:
      return 'ADMIN';
  }
}

class AppUser {
  const AppUser({
    required this.id,
    required this.email,
    required this.role,
    required this.preferredLanguage,
    this.fullName,
    this.phone,
    this.notifyOnMissedDose,
    this.memberSince,
    this.photoUpdatedAt,
  });

  final String id;
  final String email;
  final AppRole role;
  final String preferredLanguage;
  final String? fullName;

  /// Optional contact number from Edit Profile.
  final String? phone;

  /// Only meaningful for a caregiver account; null for an elder/admin.
  final bool? notifyOnMissedDose;

  /// When the account was created (the profile's "member since"); null from an older backend.
  final DateTime? memberSince;

  /// When the profile photo last changed; null when there is no photo. The photo itself is
  /// fetched separately (GET /api/users/me/photo) and refetched whenever this changes.
  final DateTime? photoUpdatedAt;

  bool get hasPhoto => photoUpdatedAt != null;

  /// A short, friendly display name — falls back to the part of the email before '@'.
  String get displayName => fullName?.trim().isNotEmpty == true ? fullName! : email.split('@').first;

  factory AppUser.fromJson(Map<String, dynamic> json) => AppUser(
    id: json['id'] as String,
    email: json['email'] as String,
    role: appRoleFromString(json['role'] as String),
    preferredLanguage: json['preferredLanguage'] as String? ?? 'en',
    fullName: json['fullName'] as String?,
    phone: json['phone'] as String?,
    notifyOnMissedDose: json['notifyOnMissedDose'] as bool?,
    memberSince: _parseDate(json['memberSince']),
    photoUpdatedAt: _parseDate(json['photoUpdatedAt']),
  );

  static DateTime? _parseDate(Object? value) => value is String ? DateTime.tryParse(value)?.toLocal() : null;

  /// A copy with the Edit Profile fields replaced. Pass `phone: null` with [clearPhone] to remove it.
  AppUser copyWith({String? fullName, String? phone, bool clearPhone = false, String? preferredLanguage, bool? notifyOnMissedDose}) => AppUser(
    id: id,
    email: email,
    role: role,
    preferredLanguage: preferredLanguage ?? this.preferredLanguage,
    fullName: fullName ?? this.fullName,
    phone: clearPhone ? null : (phone ?? this.phone),
    notifyOnMissedDose: notifyOnMissedDose ?? this.notifyOnMissedDose,
    memberSince: memberSince,
    photoUpdatedAt: photoUpdatedAt,
  );
}
