import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/health_platform_service.dart';
import '../data/wearables_repository.dart';
import '../domain/health_sample_mapping.dart';
import '../domain/wearable_models.dart';

// Keyed by elderId: null = the signed-in elder; a caregiver passes a linked elder's id (the backend
// checks the ACCEPTED link and the elder's sharing choice).

final wearableStatusProvider = FutureProvider.autoDispose.family<WearableStatus, String?>((ref, elderId) {
  return ref.watch(wearablesRepositoryProvider).status(elderId: elderId);
});

typedef HealthSummaryKey = ({String? elderId, int days});

final healthSummaryProvider = FutureProvider.autoDispose.family<HealthSummary, HealthSummaryKey>((ref, key) {
  return ref.watch(wearablesRepositoryProvider).summary(elderId: key.elderId, days: key.days);
});

typedef MetricHistoryKey = ({String metric, String? elderId, int days});

final metricHistoryProvider = FutureProvider.autoDispose.family<MetricHistory, MetricHistoryKey>((ref, key) {
  return ref.watch(wearablesRepositoryProvider).history(key.metric, elderId: key.elderId, days: key.days);
});

void refreshWearables(WidgetRef ref) {
  ref.invalidate(wearableStatusProvider);
  ref.invalidate(healthSummaryProvider);
  ref.invalidate(metricHistoryProvider);
}

/// Result of a sync attempt, in plain words for the UI.
class SyncOutcome {
  const SyncOutcome(this.message, {this.failed = false});
  final String message;
  final bool failed;
}

/// Incremental, deduplicated sync from the platform health store to the backend.
///
/// - Reads from the last successful sync (minus a day of overlap — duplicates are rejected by the
///   server) or, the first time, the last 30 days.
/// - Uploads in batches; a failure is reported to the backend so "last sync" stays honest, and
///   the next sync simply retries the same window.
/// - Runs when the elder taps Sync Now or opens the app; the OS does not guarantee background or
///   real-time updates, and the app never claims it.
class WearableSyncService {
  WearableSyncService(this._repo, this._platform);
  final WearablesRepository _repo;
  final HealthPlatformService _platform;

  static const _batch = 2000;
  static const _firstSyncDays = 30;

  Future<SyncOutcome> syncNow(WearableStatus status, {DateTime? now}) async {
    if (status.demoMode) {
      await _repo.demoReload();
      return const SyncOutcome('Demo data reloaded (synthetic — not real readings).');
    }
    final connection = status.activeConnection;
    if (connection == null) return const SyncOutcome('Connect a wearable first.', failed: true);
    if (!_platform.isSupported) {
      return const SyncOutcome('Syncing needs the Sathi app on your Android phone or iPhone.', failed: true);
    }
    final to = now ?? DateTime.now();
    final from = connection.lastSyncAt?.subtract(const Duration(days: 1)) ?? to.subtract(const Duration(days: _firstSyncDays));
    try {
      final samples = await _platform.read(connection.grantedMetrics.toSet(), from, to);
      final records = mapSamplesToRecords(samples, connection.grantedMetrics.toSet());
      var saved = 0;
      if (records.isEmpty) {
        await _repo.sync(connection.platform, const []);
      }
      for (var i = 0; i < records.length; i += _batch) {
        final r = await _repo.sync(connection.platform, records.sublist(i, i + _batch > records.length ? records.length : i + _batch));
        saved += r.inserted + r.updated;
      }
      return SyncOutcome(saved == 0 ? 'Up to date — no new readings.' : 'Synced $saved new reading${saved == 1 ? '' : 's'}.');
    } catch (e) {
      try {
        await _repo.reportSyncFailure(connection.platform, e.toString().split('\n').first);
      } catch (_) {}
      return const SyncOutcome("Sync didn't finish. Your earlier data is safe — please try again.", failed: true);
    }
  }
}

final wearableSyncServiceProvider = Provider<WearableSyncService>(
  (ref) => WearableSyncService(ref.watch(wearablesRepositoryProvider), ref.watch(healthPlatformServiceProvider)),
);

/// Foreground "periodic" sync: when the elder opens or returns to the app and the last successful
/// sync is over an hour old. The OS does not guarantee background execution, so the app does not
/// promise continuous updates. Never runs in demo mode or on web. Errors are swallowed (reported
/// to the backend by the sync service).
Future<void> autoSyncWearablesIfStale(WidgetRef ref, {Duration staleAfter = const Duration(hours: 1)}) async {
  try {
    final platform = ref.read(healthPlatformServiceProvider);
    if (!platform.isSupported) return;
    final status = await ref.read(wearablesRepositoryProvider).status();
    final c = status.activeConnection;
    if (status.demoMode || c == null) return;
    final last = c.lastSyncAt;
    if (last != null && DateTime.now().difference(last) < staleAfter) return;
    await ref.read(wearableSyncServiceProvider).syncNow(status);
    refreshWearables(ref);
  } catch (_) {}
}
