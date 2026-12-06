/// Find Caregivers: verified professionals families can search, save and book.
library;

DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;

/// "₹500" from paise.
String rupees(int paise) {
  final r = paise ~/ 100;
  final s = r.toString();
  if (s.length <= 3) return '₹$s';
  final last3 = s.substring(s.length - 3);
  var rest = s.substring(0, s.length - 3);
  final parts = <String>[];
  while (rest.length > 2) {
    parts.insert(0, rest.substring(rest.length - 2));
    rest = rest.substring(0, rest.length - 2);
  }
  if (rest.isNotEmpty) parts.insert(0, rest);
  return '₹${parts.join(',')},$last3';
}

/// "9:00 AM" from minutes after midnight.
String slotLabel(int startMinute) {
  final h = startMinute ~/ 60, m = startMinute % 60;
  final h12 = h % 12 == 0 ? 12 : h % 12;
  return '$h12:${m.toString().padLeft(2, '0')} ${h < 12 ? 'AM' : 'PM'}';
}

class Rating {
  const Rating({this.average, this.count = 0});
  final double? average;
  final int count;
  factory Rating.fromJson(Map<String, dynamic>? j) => Rating(average: (j?['average'] as num?)?.toDouble(), count: (j?['count'] as num?)?.toInt() ?? 0);
}

class ProService {
  const ProService({required this.id, required this.title, this.description});
  final String id;
  final String title;
  final String? description;
  factory ProService.fromJson(Map<String, dynamic> j) => ProService(id: j['id'] as String, title: j['title'] as String, description: j['description'] as String?);
}

class ProReview {
  const ProReview({required this.id, required this.rating, this.comment, required this.authorName, required this.createdAt});
  final String id;
  final int rating;
  final String? comment;
  final String authorName;
  final DateTime createdAt;
  factory ProReview.fromJson(Map<String, dynamic> j) => ProReview(
    id: j['id'] as String,
    rating: (j['rating'] as num).toInt(),
    comment: j['comment'] as String?,
    authorName: j['authorName'] as String? ?? 'SathiAI user',
    createdAt: _date(j['createdAt']) ?? DateTime.now(),
  );
}

class Professional {
  const Professional({
    required this.id,
    required this.fullName,
    this.headline,
    required this.primaryService,
    this.serviceTypes = const [],
    this.skills = const [],
    this.city,
    this.hourlyRatePaise,
    this.yearsExperience,
    this.verified = false,
    this.rating = const Rating(),
    this.isFavorite = false,
    this.photoUpdatedAt,
    this.bookable = false,
    this.about,
    this.phone,
    this.services = const [],
    this.reviews = const [],
  });

  final String id;
  final String fullName;
  final String? headline;
  final String primaryService;
  final List<String> serviceTypes;
  final List<String> skills;
  final String? city;
  final int? hourlyRatePaise;
  final int? yearsExperience;
  final bool verified;
  final Rating rating;
  final bool isFavorite;
  final String? photoUpdatedAt;
  final bool bookable;
  // Detail only.
  final String? about;
  final String? phone;
  final List<ProService> services;
  final List<ProReview> reviews;

  factory Professional.fromJson(Map<String, dynamic> j) => Professional(
    id: j['id'] as String,
    fullName: j['fullName'] as String,
    headline: j['headline'] as String?,
    primaryService: j['primaryService'] as String? ?? 'ELDER_CARE',
    serviceTypes: [...?(j['serviceTypes'] as List?)?.cast<String>()],
    skills: [...?(j['skills'] as List?)?.cast<String>()],
    city: j['city'] as String?,
    hourlyRatePaise: (j['hourlyRatePaise'] as num?)?.toInt(),
    yearsExperience: (j['yearsExperience'] as num?)?.toInt(),
    verified: j['verified'] as bool? ?? false,
    rating: Rating.fromJson(j['rating'] as Map<String, dynamic>?),
    isFavorite: j['isFavorite'] as bool? ?? false,
    photoUpdatedAt: j['photoUpdatedAt'] as String?,
    bookable: j['bookable'] as bool? ?? false,
    about: j['about'] as String?,
    phone: j['phone'] as String?,
    services: [for (final s in (j['services'] as List?) ?? const []) ProService.fromJson(s as Map<String, dynamic>)],
    reviews: [for (final r in (j['reviews'] as List?) ?? const []) ProReview.fromJson(r as Map<String, dynamic>)],
  );
}

class DaySlots {
  const DaySlots({required this.date, required this.slots});
  final String date; // YYYY-MM-DD
  final List<({int startMinute, bool available})> slots;
  DateTime get day => DateTime.parse(date);
  factory DaySlots.fromJson(Map<String, dynamic> j) => DaySlots(
    date: j['date'] as String,
    slots: [
      for (final s in (j['slots'] as List)) (startMinute: ((s as Map)['startMinute'] as num).toInt(), available: s['available'] as bool),
    ],
  );
}

class BookingActions {
  const BookingActions({this.cancel = false, this.reschedule = false, this.edit = false, this.review = false});
  final bool cancel, reschedule, edit, review;
  factory BookingActions.fromJson(Map<String, dynamic>? j) =>
      BookingActions(cancel: j?['cancel'] == true, reschedule: j?['reschedule'] == true, edit: j?['edit'] == true, review: j?['review'] == true);
}

class CareBooking {
  const CareBooking({
    required this.id,
    required this.professionalId,
    required this.professionalName,
    this.headline,
    this.phone,
    this.city,
    this.verified = false,
    this.yearsExperience,
    this.rating = const Rating(),
    this.photoUpdatedAt,
    required this.elderId,
    this.elderName,
    required this.serviceTitle,
    this.serviceDescription,
    required this.startAt,
    required this.endAt,
    required this.address,
    required this.totalPaise,
    required this.paymentStatus,
    required this.status,
    this.can = const BookingActions(),
  });

  final String id;
  final String professionalId;
  final String professionalName;
  final String? headline;
  final String? phone;
  final String? city;
  final bool verified;
  final int? yearsExperience;
  final Rating rating;
  final String? photoUpdatedAt;
  final String elderId;
  final String? elderName;
  final String serviceTitle;
  final String? serviceDescription;
  final DateTime startAt;
  final DateTime endAt;
  final String address;
  final int totalPaise;
  final String paymentStatus; // UNPAID | PAID
  final String status; // CONFIRMED | CANCELLED | COMPLETED
  final BookingActions can;

  factory CareBooking.fromJson(Map<String, dynamic> j) {
    final p = (j['professional'] as Map<String, dynamic>?) ?? const {};
    return CareBooking(
      id: j['id'] as String,
      professionalId: j['professionalId'] as String,
      professionalName: j['professionalName'] as String? ?? 'Caregiver',
      headline: p['headline'] as String?,
      phone: p['phone'] as String?,
      city: p['city'] as String?,
      verified: p['verified'] as bool? ?? false,
      yearsExperience: (p['yearsExperience'] as num?)?.toInt(),
      rating: Rating.fromJson(p['rating'] as Map<String, dynamic>?),
      photoUpdatedAt: p['photoUpdatedAt'] as String?,
      elderId: j['elderId'] as String,
      elderName: j['elderName'] as String?,
      serviceTitle: j['serviceTitle'] as String,
      serviceDescription: j['serviceDescription'] as String?,
      startAt: _date(j['startAt'])!,
      endAt: _date(j['endAt'])!,
      address: j['address'] as String,
      totalPaise: (j['totalPaise'] as num).toInt(),
      paymentStatus: j['paymentStatus'] as String,
      status: j['status'] as String,
      can: BookingActions.fromJson(j['can'] as Map<String, dynamic>?),
    );
  }
}
