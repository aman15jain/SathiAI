import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../medicines/data/medicines_repository.dart';
import '../../medicines/domain/medicine_models.dart';
import '../data/medication_safety_repository.dart';
import '../domain/medication_safety_models.dart';

// Every provider here is keyed by elderId: null = the signed-in elder; a caregiver passes the
// linked elder's id and the backend (resolveElderScope) checks the ACCEPTED family link. The app
// never decides access itself and never caches these results — stale safety data is not shown.

final safetySummaryProvider = FutureProvider.autoDispose.family<SafetySummary, String?>((ref, elderId) {
  return ref.watch(medicationSafetyRepositoryProvider).summary(elderId: elderId);
});

final safetyTimelineProvider = FutureProvider.autoDispose.family<List<TimelineEntry>, String?>((ref, elderId) {
  return ref.watch(medicationSafetyRepositoryProvider).timeline(elderId: elderId);
});

final sideEffectReportsProvider = FutureProvider.autoDispose.family<List<SideEffectReportEntry>, String?>((ref, elderId) {
  return ref.watch(medicationSafetyRepositoryProvider).sideEffectReports(elderId: elderId);
});

final healthProfileProvider = FutureProvider.autoDispose.family<HealthProfile, String?>((ref, elderId) {
  return ref.watch(medicationSafetyRepositoryProvider).healthProfile(elderId: elderId);
});

/// The elder's active medicines (read-only for caregivers).
final elderMedicinesProvider = FutureProvider.autoDispose.family<List<Medicine>, String?>((ref, elderId) {
  return ref.watch(medicinesRepositoryProvider).listMedicines(elderId: elderId);
});

/// 30-day adherence (taken / skipped / missed) from the existing adherence endpoint.
final elderAdherenceProvider = FutureProvider.autoDispose.family<AdherenceSummary, String?>((ref, elderId) {
  return ref.watch(medicinesRepositoryProvider).adherenceSummary(elderId: elderId);
});

typedef MedicineKey = ({String medicineId, String? elderId});

/// Deterministic: prescription comparison, safety status and concerns for one medicine.
final medicineOverviewProvider = FutureProvider.autoDispose.family<MedicineOverview, MedicineKey>((ref, key) {
  return ref.watch(medicationSafetyRepositoryProvider).medicineOverview(key.medicineId, elderId: key.elderId);
});

/// Knowledge-base information (via Node → AI service). May fail on its own without affecting the
/// deterministic overview above.
final medicineInformationProvider = FutureProvider.autoDispose.family<MedicineInformation, MedicineKey>((ref, key) {
  return ref.watch(medicationSafetyRepositoryProvider).medicineInformation(key.medicineId, elderId: key.elderId);
});

final medicineSchedulesForProvider = FutureProvider.autoDispose.family<List<MedicineSchedule>, MedicineKey>((ref, key) {
  return ref.watch(medicinesRepositoryProvider).listSchedules(medicineId: key.medicineId, elderId: key.elderId);
});

/// Call after any medication event (dose confirmed/skipped, medicine or prescription changed,
/// side effect reported): the backend re-checked safety, so every cached view is refetched.
void refreshMedicationSafety(WidgetRef ref) {
  ref.invalidate(safetySummaryProvider);
  ref.invalidate(safetyTimelineProvider);
  ref.invalidate(sideEffectReportsProvider);
  ref.invalidate(elderMedicinesProvider);
  ref.invalidate(elderAdherenceProvider);
  ref.invalidate(medicineOverviewProvider);
}
