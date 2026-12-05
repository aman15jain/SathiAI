import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../domain/medication_safety_models.dart';

/// Medication safety endpoints (Flutter → Node only). Reads take an optional [elderId] so a linked
/// caregiver can view an elder's data — the backend enforces the accepted family link. Writes to
/// the elder's own health data are elder-only on the backend.
class MedicationSafetyRepository {
  MedicationSafetyRepository(this._dio);
  final Dio _dio;

  Future<SafetySummary> summary({String? elderId}) async {
    final res = await _dio.get<Map<String, dynamic>>('/api/medication-safety/summary', queryParameters: {'elderId': ?elderId});
    return SafetySummary.fromJson(res.data!);
  }

  Future<SafetyCheckSnapshot?> runCheck({String? elderId}) async {
    final res = await _dio.post<Map<String, dynamic>>('/api/medication-safety/check', queryParameters: {'elderId': ?elderId});
    return SafetyCheckSnapshot.fromJson(res.data!['check']);
  }

  Future<void> acknowledge(String concernId) => _dio.post<void>('/api/medication-safety/concerns/$concernId/acknowledge');

  Future<void> resolve(String concernId, {String? note}) =>
      _dio.post<void>('/api/medication-safety/concerns/$concernId/resolve', data: {if (note != null && note.trim().isNotEmpty) 'note': note.trim()});

  Future<List<TimelineEntry>> timeline({String? elderId}) async {
    final res = await _dio.get<Map<String, dynamic>>('/api/medication-safety/timeline', queryParameters: {'elderId': ?elderId});
    return (res.data!['entries'] as List).map((e) => TimelineEntry.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<MedicineOverview> medicineOverview(String medicineId, {String? elderId}) async {
    final res = await _dio.get<Map<String, dynamic>>('/api/medication-safety/medicines/$medicineId', queryParameters: {'elderId': ?elderId});
    return MedicineOverview.fromJson(res.data!);
  }

  Future<MedicineInformation> medicineInformation(String medicineId, {String? elderId}) async {
    final res = await _dio.get<Map<String, dynamic>>('/api/medication-safety/medicines/$medicineId/information', queryParameters: {'elderId': ?elderId});
    return MedicineInformation.fromJson(res.data!['information'] as Map<String, dynamic>);
  }

  Future<SideEffectResult> reportSideEffect(String description) async {
    final res = await _dio.post<Map<String, dynamic>>('/api/medication-safety/side-effects', data: {'description': description, 'channel': 'TEXT'});
    return SideEffectResult.fromJson(res.data!);
  }

  Future<List<SideEffectReportEntry>> sideEffectReports({String? elderId}) async {
    final res = await _dio.get<Map<String, dynamic>>('/api/medication-safety/side-effects', queryParameters: {'elderId': ?elderId});
    return (res.data!['reports'] as List).map((e) => SideEffectReportEntry.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<HealthProfile> healthProfile({String? elderId}) async {
    final res = await _dio.get<Map<String, dynamic>>('/api/medication-safety/health-profile', queryParameters: {'elderId': ?elderId});
    return HealthProfile.fromJson(res.data!);
  }

  /// [dateOfBirth] is "YYYY-MM-DD". Only the fields given are changed.
  Future<HealthProfile> updateHealthProfile({String? dateOfBirth, OrganFunction? kidney, OrganFunction? liver, bool? noKnownAllergies}) async {
    final res = await _dio.put<Map<String, dynamic>>(
      '/api/medication-safety/health-profile',
      data: {
        'dateOfBirth': ?dateOfBirth,
        if (kidney != null) 'kidneyFunction': organFunctionToApi(kidney),
        if (liver != null) 'liverFunction': organFunctionToApi(liver),
        'noKnownAllergies': ?noKnownAllergies,
      },
    );
    return HealthProfile.fromJson(res.data!);
  }

  Future<HealthProfile> addAllergy(String substance, {String? reaction}) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/medication-safety/allergies',
      data: {'substance': substance, if (reaction != null && reaction.trim().isNotEmpty) 'reaction': reaction.trim()},
    );
    return HealthProfile.fromJson(res.data!);
  }

  Future<HealthProfile> removeAllergy(String allergyId) async {
    final res = await _dio.delete<Map<String, dynamic>>('/api/medication-safety/allergies/$allergyId');
    return HealthProfile.fromJson(res.data!);
  }
}

final medicationSafetyRepositoryProvider = Provider<MedicationSafetyRepository>((ref) => MedicationSafetyRepository(ref.watch(dioProvider)));
