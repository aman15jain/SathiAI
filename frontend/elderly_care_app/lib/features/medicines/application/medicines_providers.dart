import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/storage/local_cache.dart';
import '../data/medicines_repository.dart';
import '../domain/dose_window.dart';
import '../domain/medicine_models.dart';

/// Keeps an autoDispose provider's data for a short while after the last screen stops watching
/// it, so hopping between tabs doesn't refetch from the server every time. Anything that changes
/// the data still calls `ref.invalidate`, which refetches immediately; pull-to-refresh does too.
void _keepFor(Ref ref, [Duration duration = const Duration(seconds: 45)]) {
  final link = ref.keepAlive();
  Timer? timer;
  ref.onCancel(() => timer = Timer(duration, link.close));
  ref.onResume(() => timer?.cancel());
  ref.onDispose(() => timer?.cancel());
}

final medicinesListProvider = FutureProvider.autoDispose<List<Medicine>>((ref) {
  _keepFor(ref);
  return ref.watch(medicinesRepositoryProvider).listMedicines();
});

final todayDosesProvider = FutureProvider.autoDispose<List<MedicineDose>>((ref) {
  _keepFor(ref);
  return ref.watch(medicinesRepositoryProvider).listDoses();
});

final adherenceSummaryProvider = FutureProvider.autoDispose<AdherenceSummary>((ref) {
  _keepFor(ref);
  return ref.watch(medicinesRepositoryProvider).adherenceSummary();
});

final medicineSchedulesProvider = FutureProvider.family.autoDispose<List<MedicineSchedule>, String>((ref, medicineId) {
  return ref.watch(medicinesRepositoryProvider).listSchedules(medicineId: medicineId);
});

/// Whether `todayScheduleProvider`'s current value came from the network or from the local
/// cache (and if cached, when it was fetched) — a side channel rather than changing that
/// provider's type, so every existing consumer (`nextDoseProvider`, the schedule screen) keeps
/// working unchanged, and only screens that want to show "showing saved data from..." read this.
class ScheduleFreshness {
  const ScheduleFreshness({required this.fromCache, this.cachedAt});
  final bool fromCache;
  final DateTime? cachedAt;
  static const fresh = ScheduleFreshness(fromCache: false);
}

class ScheduleFreshnessNotifier extends Notifier<ScheduleFreshness> {
  @override
  ScheduleFreshness build() => ScheduleFreshness.fresh;
  void update(ScheduleFreshness value) => state = value;
}

final scheduleFreshnessProvider = NotifierProvider<ScheduleFreshnessNotifier, ScheduleFreshness>(ScheduleFreshnessNotifier.new);

Map<String, dynamic> _doseViewToCacheJson(DoseView v) => {
  'doseId': v.dose.id,
  'medicineId': v.dose.medicineId,
  'scheduledFor': v.dose.scheduledFor.toIso8601String(),
  'status': v.dose.status.name,
  'respondedAt': v.dose.respondedAt?.toIso8601String(),
  'medicineName': v.medicine?.name,
  'dosage': v.medicine?.dosage,
};

DoseStatus _statusFromCacheName(String name) => DoseStatus.values.firstWhere((s) => s.name == name, orElse: () => DoseStatus.scheduled);

DoseView _doseViewFromCacheJson(Map<String, dynamic> json) {
  final medicineName = json['medicineName'] as String?;
  return DoseView(
    dose: MedicineDose(
      id: json['doseId'] as String,
      medicineId: json['medicineId'] as String,
      scheduledFor: DateTime.parse(json['scheduledFor'] as String),
      status: _statusFromCacheName(json['status'] as String),
      respondedAt: json['respondedAt'] == null ? null : DateTime.parse(json['respondedAt'] as String),
    ),
    medicine: medicineName == null
        ? null
        : Medicine(id: json['medicineId'] as String, name: medicineName, dosage: json['dosage'] as String? ?? '', isActive: true),
  );
}

/// Joins today's doses to their medicine (name/dosage) for display, with an offline fallback:
/// a genuine network failure (no response at all — see `AppFailure.isNetworkError`) falls back
/// to the last successfully-fetched schedule instead of an error screen. A real 4xx/5xx is not
/// swallowed this way — only "we couldn't reach the server at all" is.
final todayScheduleProvider = FutureProvider.autoDispose<List<DoseView>>((ref) async {
  final cache = ref.watch(localCacheProvider);
  try {
    final medicines = await ref.watch(medicinesListProvider.future);
    final doses = await ref.watch(todayDosesProvider.future);
    final byId = {for (final m in medicines) m.id: m};
    final views = doses.map((d) => DoseView(dose: d, medicine: byId[d.medicineId])).toList()
      ..sort((a, b) => a.dose.scheduledFor.compareTo(b.dose.scheduledFor));

    ref.read(scheduleFreshnessProvider.notifier).update(ScheduleFreshness.fresh);
    unawaited(cache.saveTodaysSchedule(views.map(_doseViewToCacheJson).toList()));
    return views;
  } catch (e) {
    if (!AppFailure.isNetworkError(e)) rethrow;
    final cached = await cache.readTodaysSchedule();
    if (cached == null) rethrow;

    ref.read(scheduleFreshnessProvider.notifier).update(ScheduleFreshness(fromCache: true, cachedAt: cached.cachedAt));
    return cached.doses.map(_doseViewFromCacheJson).toList();
  }
});

/// "Now", re-emitted every 30 seconds so dose windows (and the Take button) open and close on
/// their own while a screen is on display, without the user having to pull to refresh.
final clockProvider = StreamProvider.autoDispose<DateTime>((ref) async* {
  yield DateTime.now();
  yield* Stream.periodic(const Duration(seconds: 30), (_) => DateTime.now());
});

/// Doses from today through tomorrow, fetched once (not on every clock tick) — only used to
/// find tomorrow's first dose when nothing is left today.
final _upcomingDosesProvider = FutureProvider.autoDispose<List<DoseView>>((ref) async {
  final now = DateTime.now();
  final medicines = await ref.watch(medicinesListProvider.future);
  final byId = {for (final m in medicines) m.id: m};
  final doses = await ref.watch(medicinesRepositoryProvider).listDoses(from: now, to: DateTime(now.year, now.month, now.day + 1));
  return doses.map((d) => DoseView(dose: d, medicine: byId[d.medicineId])).toList()
    ..sort((a, b) => a.dose.scheduledFor.compareTo(b.dose.scheduledFor));
});

/// The doses the Home screen shows, each with its own Take button:
///  * every pending dose whose take window is open right now (several medicines due at the same
///    time all appear together), or, if none is due,
///  * the next upcoming dose — plus any others scheduled for that same moment — with their buttons
///    disabled until the window opens. Falls back (best-effort) to tomorrow's first doses when
///    nothing is left today. Empty means "all caught up".
final nextDosesProvider = FutureProvider.autoDispose<List<DoseView>>((ref) async {
  final views = await ref.watch(todayScheduleProvider.future);
  final now = ref.watch(clockProvider).value ?? DateTime.now();

  final due = views.where((v) => v.dose.canRespond(now)).toList();
  if (due.isNotEmpty) return due;

  List<DoseView> firstGroup(Iterable<DoseView> candidates) {
    final pending = candidates.where((v) => v.dose.isPending && !v.dose.isEffectivelyMissed(now)).toList();
    if (pending.isEmpty) return const [];
    final first = pending.first.dose.scheduledFor;
    return pending.where((v) => v.dose.scheduledFor == first).toList();
  }

  final today = firstGroup(views);
  if (today.isNotEmpty) return today;

  try {
    final upcoming = await ref.watch(_upcomingDosesProvider.future);
    return firstGroup(upcoming.where((v) => v.dose.scheduledFor.isAfter(now)));
  } catch (_) {
    // Offline or server hiccup: "nothing more today" is still a correct answer to show.
    return const [];
  }
});
