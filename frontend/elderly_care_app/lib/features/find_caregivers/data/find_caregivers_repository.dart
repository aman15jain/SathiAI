import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../domain/find_caregivers_models.dart';

/// /api/professionals and /api/care-bookings on the Node backend.
class FindCaregiversRepository {
  FindCaregiversRepository(this._dio);
  final Dio _dio;

  Future<List<Professional>> search({String? q, String? service, bool favorites = false}) async {
    final res = await _dio.get<Map<String, dynamic>>('/api/professionals', queryParameters: {
      if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
      'service': ?service,
      if (favorites) 'favorites': 'true',
    });
    return [for (final p in res.data!['professionals'] as List) Professional.fromJson(p as Map<String, dynamic>)];
  }

  Future<Professional> detail(String id) async {
    final res = await _dio.get<Map<String, dynamic>>('/api/professionals/$id');
    return Professional.fromJson(res.data!['professional'] as Map<String, dynamic>);
  }

  Future<List<ProReview>> reviews(String id) async {
    final res = await _dio.get<Map<String, dynamic>>('/api/professionals/$id/reviews', queryParameters: {'limit': 50});
    return [for (final r in res.data!['reviews'] as List) ProReview.fromJson(r as Map<String, dynamic>)];
  }

  Future<List<DaySlots>> slots(String id, {int days = 7}) async {
    final res = await _dio.get<Map<String, dynamic>>('/api/professionals/$id/slots', queryParameters: {'days': days});
    return [for (final d in res.data!['days'] as List) DaySlots.fromJson(d as Map<String, dynamic>)];
  }

  Future<Uint8List?> photo(String id) async {
    try {
      final res = await _dio.get<List<int>>('/api/professionals/$id/photo', options: Options(responseType: ResponseType.bytes));
      final data = res.data;
      return data == null || data.isEmpty ? null : Uint8List.fromList(data);
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return null;
      rethrow;
    }
  }

  Future<void> setFavorite(String id, bool favorite) =>
      favorite ? _dio.put<void>('/api/professionals/$id/favorite') : _dio.delete<void>('/api/professionals/$id/favorite');

  Future<String?> lastAddress({String? elderId}) async {
    final res = await _dio.get<Map<String, dynamic>>('/api/care-bookings/last-address', queryParameters: {'elderId': ?elderId});
    return res.data!['address'] as String?;
  }

  Future<CareBooking> book({
    required String professionalId,
    String? elderId,
    String? serviceId,
    required String date,
    required int startMinute,
    required String address,
  }) async {
    final res = await _dio.post<Map<String, dynamic>>('/api/care-bookings', data: {
      'professionalId': professionalId,
      'elderId': ?elderId,
      'serviceId': ?serviceId,
      'date': date,
      'startMinute': startMinute,
      'address': address,
    });
    return CareBooking.fromJson(res.data!['booking'] as Map<String, dynamic>);
  }

  Future<List<CareBooking>> bookings({String? elderId, String scope = 'upcoming'}) async {
    final res = await _dio.get<Map<String, dynamic>>('/api/care-bookings', queryParameters: {'elderId': ?elderId, 'scope': scope});
    return [for (final b in res.data!['bookings'] as List) CareBooking.fromJson(b as Map<String, dynamic>)];
  }

  Future<CareBooking> booking(String id) async {
    final res = await _dio.get<Map<String, dynamic>>('/api/care-bookings/$id');
    return CareBooking.fromJson(res.data!['booking'] as Map<String, dynamic>);
  }

  Future<CareBooking> _post(String path, [Object? data]) async {
    final res = await _dio.post<Map<String, dynamic>>(path, data: data ?? const {});
    return CareBooking.fromJson(res.data!['booking'] as Map<String, dynamic>);
  }

  Future<CareBooking> reschedule(String id, String date, int startMinute) => _post('/api/care-bookings/$id/reschedule', {'date': date, 'startMinute': startMinute});
  Future<CareBooking> cancel(String id) => _post('/api/care-bookings/$id/cancel');

  Future<CareBooking> changeAddress(String id, String address) async {
    final res = await _dio.patch<Map<String, dynamic>>('/api/care-bookings/$id', data: {'address': address});
    return CareBooking.fromJson(res.data!['booking'] as Map<String, dynamic>);
  }

  Future<void> review(String id, int rating, String comment) =>
      _dio.post<void>('/api/care-bookings/$id/review', data: {'rating': rating, if (comment.trim().isNotEmpty) 'comment': comment.trim()});
}

final findCaregiversRepositoryProvider = Provider<FindCaregiversRepository>((ref) => FindCaregiversRepository(ref.watch(dioProvider)));

typedef CaregiverQuery = ({String q, String? service, bool favorites});

final caregiverSearchProvider = FutureProvider.autoDispose.family<List<Professional>, CaregiverQuery>(
  (ref, q) => ref.watch(findCaregiversRepositoryProvider).search(q: q.q, service: q.service, favorites: q.favorites),
);

final professionalDetailProvider = FutureProvider.autoDispose.family<Professional, String>((ref, id) => ref.watch(findCaregiversRepositoryProvider).detail(id));
final professionalReviewsProvider = FutureProvider.autoDispose.family<List<ProReview>, String>((ref, id) => ref.watch(findCaregiversRepositoryProvider).reviews(id));
final professionalSlotsProvider = FutureProvider.autoDispose.family<List<DaySlots>, String>((ref, id) => ref.watch(findCaregiversRepositoryProvider).slots(id));
final professionalPhotoProvider = FutureProvider.autoDispose.family<Uint8List?, ({String id, String? version})>(
  (ref, k) => k.version == null ? Future.value(null) : ref.watch(findCaregiversRepositoryProvider).photo(k.id),
);
final careBookingProvider = FutureProvider.autoDispose.family<CareBooking, String>((ref, id) => ref.watch(findCaregiversRepositoryProvider).booking(id));
final upcomingBookingsProvider = FutureProvider.autoDispose.family<List<CareBooking>, String?>(
  (ref, elderId) => ref.watch(findCaregiversRepositoryProvider).bookings(elderId: elderId),
);
