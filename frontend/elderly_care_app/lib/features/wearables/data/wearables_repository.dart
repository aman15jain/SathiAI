import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../domain/wearable_models.dart';

/// Wearable endpoints on the Node backend (Flutter never talks to the database or AI service).
/// Reads take an optional [elderId] for a caregiver; the backend checks the ACCEPTED family link
/// and that the elder chose to share. Writes are the elder's own.
class WearablesRepository {
  WearablesRepository(this._dio);
  final Dio _dio;

  Future<WearableStatus> status({String? elderId}) async {
    final res = await _dio.get<Map<String, dynamic>>('/api/wearables/status', queryParameters: {'elderId': ?elderId});
    return WearableStatus.fromJson(res.data!);
  }

  Future<HealthSummary> summary({String? elderId, int days = 7}) async {
    final res = await _dio.get<Map<String, dynamic>>('/api/wearables/summary', queryParameters: {'elderId': ?elderId, 'days': days});
    return HealthSummary.fromJson(res.data!);
  }

  Future<MetricHistory> history(String metric, {String? elderId, int days = 7}) async {
    final res = await _dio.get<Map<String, dynamic>>('/api/wearables/metrics/$metric', queryParameters: {'elderId': ?elderId, 'days': days});
    return MetricHistory.fromJson(res.data!);
  }

  Future<void> setSharing(bool share) => _dio.put<void>('/api/wearables/sharing', data: {'shareWithCaregivers': share});

  Future<void> connect(String platform, List<String> grantedMetrics) =>
      _dio.post<void>('/api/wearables/connect', data: {'platform': platform, 'grantedMetrics': grantedMetrics, 'consent': true});

  Future<void> disconnect(String platform) => _dio.post<void>('/api/wearables/disconnect', data: {'platform': platform});

  /// Returns (inserted, updated, duplicates, rejected).
  Future<({int inserted, int updated, int duplicates, int rejected})> sync(String platform, List<Map<String, dynamic>> records) async {
    final res = await _dio.post<Map<String, dynamic>>('/api/wearables/sync', data: {'platform': platform, 'records': records});
    final d = res.data!;
    return (inserted: d['inserted'] as int, updated: d['updated'] as int, duplicates: d['duplicates'] as int, rejected: d['rejected'] as int);
  }

  Future<void> reportSyncFailure(String platform, String error) =>
      _dio.post<void>('/api/wearables/sync-failure', data: {'platform': platform, 'error': error});

  // Demo mode only (the backend exposes these only when WEARABLE_DEMO_MODE=true).
  Future<void> demoConnect() => _dio.post<void>('/api/wearables/demo/connect');
  Future<void> demoReload({bool reset = false}) => _dio.post<void>('/api/wearables/demo/reload', data: {'reset': reset});
}

final wearablesRepositoryProvider = Provider<WearablesRepository>((ref) => WearablesRepository(ref.watch(dioProvider)));
