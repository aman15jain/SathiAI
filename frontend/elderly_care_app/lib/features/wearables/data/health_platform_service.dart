import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health/health.dart';

import '../domain/health_sample_mapping.dart';

enum HealthPlatformAvailability { available, needsInstall, unavailable }

/// The only place the app touches Google Health Connect (Android) / Apple HealthKit (iOS), via the
/// maintained `health` package. Data from any watch whose companion app writes to the platform
/// health store (Samsung Health, Fitbit, Pixel Watch, Apple Watch, ...) arrives through here — no
/// vendor SDKs and no deprecated Google Fit APIs. READ access only; nothing is ever written.
///
/// A concrete class behind a Riverpod provider so tests (and the web build, where the platform
/// health stores don't exist) replace it — same pattern as LocationService/PhoneService.
class HealthPlatformService {
  HealthPlatformService() : _health = Health();
  final Health _health;
  bool _configured = false;

  /// Health stores exist only in the Android/iOS apps.
  bool get isSupported => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  String get platformId => defaultTargetPlatform == TargetPlatform.iOS ? 'APPLE_HEALTH' : 'HEALTH_CONNECT';
  String get platformLabel => defaultTargetPlatform == TargetPlatform.iOS ? 'Apple Health' : 'Health Connect';

  Future<void> _configure() async {
    if (_configured) return;
    await _health.configure();
    _configured = true;
  }

  Future<HealthPlatformAvailability> availability() async {
    if (!isSupported) return HealthPlatformAvailability.unavailable;
    await _configure();
    if (defaultTargetPlatform != TargetPlatform.android) return HealthPlatformAvailability.available;
    final status = await _health.getHealthConnectSdkStatus();
    return switch (status) {
      HealthConnectSdkStatus.sdkAvailable => HealthPlatformAvailability.available,
      HealthConnectSdkStatus.sdkUnavailableProviderUpdateRequired => HealthPlatformAvailability.needsInstall,
      _ => HealthPlatformAvailability.unavailable,
    };
  }

  Future<void> installHealthConnect() => _health.installHealthConnect();

  List<HealthDataType> _typesFor(Iterable<String> metrics) {
    final names = {for (final m in metrics) ...?platformTypesForMetric[m]};
    return HealthDataType.values.where((t) => names.contains(t.name) && _health.isDataTypeAvailable(t)).toList();
  }

  /// Shows the platform's own permission screen for the chosen metrics (read only) and returns the
  /// metrics actually granted. Android reports per-type grants; iOS deliberately hides read grants,
  /// so there the requested metrics are returned and an unshared type simply yields no data.
  Future<List<String>> requestPermissions(List<String> metrics) async {
    await _configure();
    final types = _typesFor(metrics);
    if (types.isEmpty) return const [];
    final ok = await _health.requestAuthorization(types, permissions: List.filled(types.length, HealthDataAccess.READ));
    if (!ok) return const [];
    if (defaultTargetPlatform == TargetPlatform.android) {
      // Longer history (beyond Health Connect's default 30 days) is optional.
      try {
        if (await _health.isHealthDataHistoryAvailable()) await _health.requestHealthDataHistoryAuthorization();
      } catch (_) {}
      final granted = <String>[];
      for (final m in metrics) {
        final mTypes = _typesFor([m]);
        if (mTypes.isEmpty) continue;
        for (final t in mTypes) {
          if (await _health.hasPermissions([t], permissions: [HealthDataAccess.READ]) == true) {
            granted.add(m);
            break;
          }
        }
      }
      return granted;
    }
    return metrics.where((m) => _typesFor([m]).isNotEmpty).toList();
  }

  /// Reads [from]..[to] for the granted metrics. Steps are read as per-day totals from the
  /// platform's own aggregation (which removes overlap between phone and watch).
  Future<List<RawHealthSample>> read(Set<String> granted, DateTime from, DateTime to) async {
    await _configure();
    final types = _typesFor(granted.where((m) => m != 'STEPS'));
    final out = <RawHealthSample>[];
    if (types.isNotEmpty) {
      final points = await _health.getHealthDataFromTypes(types: types, startTime: from, endTime: to);
      for (final p in points) {
        final v = p.value;
        out.add(
          RawHealthSample(
            type: p.type.name,
            value: v is NumericHealthValue ? v.numericValue.toDouble() : null,
            unit: p.unit.name,
            from: p.dateFrom,
            to: p.dateTo,
            uuid: p.uuid,
            sourceName: p.sourceName,
            device: p.deviceModel,
            workoutType: v is WorkoutHealthValue ? v.workoutActivityType.name : null,
          ),
        );
      }
    }
    if (granted.contains('STEPS')) {
      var day = DateTime(from.year, from.month, from.day);
      while (day.isBefore(to)) {
        final next = DateTime(day.year, day.month, day.day + 1);
        final end = next.isAfter(to) ? to : next;
        final steps = await _health.getTotalStepsInInterval(day, end);
        if (steps > 0) {
          out.add(RawHealthSample(type: 'STEPS_DAILY_TOTAL', value: steps.toDouble(), unit: 'COUNT', from: day, to: end, sourceName: platformLabel));
        }
        day = next;
      }
    }
    return out;
  }

  /// Android: removes all Health Connect permissions for SathiAI. iOS has no API for this (the
  /// user turns access off in Settings ▸ Health ▸ Data Access), so the app just stops syncing.
  Future<void> revokePermissions() async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      await _configure();
      await _health.revokePermissions();
    }
  }
}

final healthPlatformServiceProvider = Provider<HealthPlatformService>((ref) => HealthPlatformService());
