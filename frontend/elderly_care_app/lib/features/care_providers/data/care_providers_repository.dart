import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../domain/care_provider.dart';

/// /api/care-providers on the Node backend. The elder reads their own list; a caregiver passes
/// [elderId] and the backend checks the ACCEPTED family link. Only caregivers can change it.
class CareProvidersRepository {
  CareProvidersRepository(this._dio);
  final Dio _dio;

  Future<List<CareProvider>> list({String? elderId}) async {
    final res = await _dio.get<Map<String, dynamic>>('/api/care-providers', queryParameters: {'elderId': ?elderId});
    return (res.data!['providers'] as List).map((p) => CareProvider.fromJson(p as Map<String, dynamic>)).toList();
  }

  Future<CareProvider> create(String elderId, CareProviderInput input) async {
    final res = await _dio.post<Map<String, dynamic>>('/api/care-providers', data: {'elderId': elderId, ...input.toJson()});
    return CareProvider.fromJson(res.data!['provider'] as Map<String, dynamic>);
  }

  Future<CareProvider> update(String id, CareProviderInput input) async {
    final res = await _dio.patch<Map<String, dynamic>>('/api/care-providers/$id', data: input.toJson());
    return CareProvider.fromJson(res.data!['provider'] as Map<String, dynamic>);
  }

  Future<void> delete(String id) => _dio.delete<void>('/api/care-providers/$id');
}

final careProvidersRepositoryProvider = Provider<CareProvidersRepository>((ref) => CareProvidersRepository(ref.watch(dioProvider)));
