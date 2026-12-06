import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../home/application/caregiver_home_providers.dart';
import '../../medicines/application/medicines_providers.dart';
import '../../wearables/application/wearables_providers.dart';
import '../data/health_tracker_repository.dart';
import '../domain/health_tracker_models.dart';

// Keyed by elderId: null = the signed-in elder; a caregiver passes a linked elder's id.

typedef TrackerKey = ({String? elderId, int days});

final healthOverviewProvider = FutureProvider.autoDispose.family<TrackerOverview, TrackerKey>((ref, key) {
  return ref.watch(healthTrackerRepositoryProvider).overview(elderId: key.elderId, days: key.days);
});

/// The few newest logs shown on the Health Tracker page.
final recentHealthLogsProvider = FutureProvider.autoDispose.family<HealthLogPage, String?>((ref, elderId) {
  return ref.watch(healthTrackerRepositoryProvider).logs(elderId: elderId, limit: recentLogCount);
});

const recentLogCount = 5;

/// Every log, newest first, a page at a time (the "View All" list).
class HealthLogsController extends AsyncNotifier<HealthLogPage> {
  HealthLogsController(this.elderId);
  final String? elderId;
  static const _page = 20;
  bool _loadingMore = false;

  @override
  Future<HealthLogPage> build() => ref.watch(healthTrackerRepositoryProvider).logs(elderId: elderId, limit: _page);

  Future<void> loadMore() async {
    final current = state.value;
    if (current == null || !current.hasMore || _loadingMore || current.logs.isEmpty) return;
    _loadingMore = true;
    try {
      final next = await ref.read(healthTrackerRepositoryProvider).logs(elderId: elderId, limit: _page, before: current.logs.last.measuredAt);
      final seen = {for (final l in current.logs) l.id};
      state = AsyncData(HealthLogPage([...current.logs, ...next.logs.where((l) => !seen.contains(l.id))], next.hasMore));
    } finally {
      _loadingMore = false;
    }
  }
}

final healthLogsControllerProvider = AsyncNotifierProvider.autoDispose.family<HealthLogsController, HealthLogPage, String?>(HealthLogsController.new);

/// Reload everything a reading can change: the tracker's own views and the wearables screens.
void refreshHealthTracker(WidgetRef ref) {
  ref.invalidate(healthOverviewProvider);
  ref.invalidate(recentHealthLogsProvider);
  ref.invalidate(healthLogsControllerProvider);
  refreshWearables(ref);
}

/// Reload the medication reminders after a dose is marked (shared with Home and Medicines).
void refreshDoses(WidgetRef ref) {
  ref.invalidate(elderTodayCareProvider);
  ref.invalidate(todayDosesProvider);
  ref.invalidate(adherenceSummaryProvider);
}
