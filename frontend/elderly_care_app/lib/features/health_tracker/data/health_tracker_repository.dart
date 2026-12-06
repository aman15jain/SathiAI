import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../domain/health_tracker_models.dart';

/// Health Tracker endpoints on the Node backend. [elderId] is null for the signed-in elder; a
/// caregiver passes a linked elder's id and the backend checks the ACCEPTED link and the elder's
/// choice to share health readings. Readings live in PostgreSQL alongside wearable data.
class HealthTrackerRepository {
  HealthTrackerRepository(this._dio);
  final Dio _dio;

  static const _base = '/api/health-tracker';

  Future<TrackerOverview> overview({String? elderId, int days = 7}) async {
    final res = await _dio.get<Map<String, dynamic>>('$_base/overview', queryParameters: {'elderId': ?elderId, 'days': days});
    return TrackerOverview.fromJson(res.data!);
  }

  Future<HealthLogPage> logs({String? elderId, int limit = 20, DateTime? before}) async {
    final res = await _dio.get<Map<String, dynamic>>(
      '$_base/logs',
      queryParameters: {'elderId': ?elderId, 'limit': limit, if (before != null) 'before': before.toUtc().toIso8601String()},
    );
    final d = res.data!;
    return HealthLogPage([for (final e in (d['logs'] as List).cast<Map<String, dynamic>>()) HealthLog.fromJson(e)], d['hasMore'] as bool? ?? false);
  }

  Future<HealthLog> add(HealthEntryDraft draft, {String? elderId}) async {
    final res = await _dio.post<Map<String, dynamic>>('$_base/logs', queryParameters: {'elderId': ?elderId}, data: draft.toJson());
    return HealthLog.fromJson(res.data!['log'] as Map<String, dynamic>);
  }

  Future<HealthLog> update(String id, HealthEntryDraft draft, {String? elderId}) async {
    final res = await _dio.patch<Map<String, dynamic>>(
      '$_base/logs/${Uri.encodeComponent(id)}',
      queryParameters: {'elderId': ?elderId},
      data: draft.toJson(includeKind: false),
    );
    return HealthLog.fromJson(res.data!['log'] as Map<String, dynamic>);
  }

  Future<void> delete(String id, {String? elderId}) => _dio.delete<void>('$_base/logs/${Uri.encodeComponent(id)}', queryParameters: {'elderId': ?elderId});
}

final healthTrackerRepositoryProvider = Provider<HealthTrackerRepository>((ref) => HealthTrackerRepository(ref.watch(dioProvider)));
