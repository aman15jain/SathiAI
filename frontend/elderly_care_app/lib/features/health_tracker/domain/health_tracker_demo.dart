import 'dart:math' as math;

import 'health_tracker_models.dart';

/// The label every demo view carries (the same words the backend's demo mode uses).
const demoPreviewLabel = 'DEMO DATA – NOT REAL HEALTH READINGS';

/// A local, synthetic example of the Health Tracker, so a family without a watch can see what
/// the page will show. It is generated on the device, never sent to the server, never mixed with
/// real readings (the page shows either this or the real data, not both), read-only, and always
/// labelled [demoPreviewLabel]. The numbers are fixed by a seed so the example looks the same each
/// time; they describe nobody.
class HealthTrackerDemo {
  HealthTrackerDemo(this.now, {required this.elder});

  final DateTime now;
  final TrackerElder elder;

  DateTime get _today => DateTime(now.year, now.month, now.day);

  TrackerOverview overview(int days) {
    final r = math.Random(42);
    double jitter(double base, double spread) => base + (r.nextDouble() * 2 - 1) * spread;
    final dates = [for (var i = days - 1; i >= 0; i--) _today.subtract(Duration(days: i))];
    final bp = [for (final d in dates) TrendPoint(d, jitter(122, 6).roundToDouble(), jitter(80, 4).roundToDouble())];
    final glucose = [for (final d in dates) TrendPoint(d, jitter(100, 8).roundToDouble())];
    final hr = [for (final d in dates) TrendPoint(d, jitter(73, 4).roundToDouble())];
    final temp = [for (final d in dates) TrendPoint(d, double.parse(jitter(36.8, 0.2).toStringAsFixed(1)))];
    final at = now.subtract(const Duration(minutes: 40));
    Reading reading(double v, String unit) => Reading(value: v, unit: unit, measuredAt: at, source: ReadingSource.demo, sourceName: 'Demo example');

    return TrackerOverview(
      elder: elder,
      canView: true,
      canAdd: false,
      days: days,
      demoMode: true,
      demoLabel: demoPreviewLabel,
      wearableConnected: false,
      vitals: TrackerVitals(
        bloodPressure: BloodPressureReading(
          systolic: bp.last.value!,
          diastolic: bp.last.second!,
          measuredAt: at,
          source: ReadingSource.demo,
          sourceName: 'Demo example',
        ),
        bloodGlucose: reading(glucose.last.value!, 'mg/dL'),
        heartRate: reading(hr.last.value!, 'bpm'),
        bodyTemperature: reading(temp.last.value!, '°C'),
        bloodOxygen: reading(97, '%'),
      ),
      trends: TrackerTrends(bloodPressure: bp, bloodGlucose: glucose, heartRate: hr, bodyTemperature: temp),
      smartwatch: SmartwatchSnapshot(
        heartRate: reading(hr.last.value!, 'bpm'),
        bloodOxygen: reading(97, '%'),
        steps: 4280,
        walkingMinutes: 46,
        sleepMinutes: 412,
        sleepEndedAt: _today.add(const Duration(hours: 6, minutes: 10)),
      ),
    );
  }

  List<HealthLog> logs() {
    final o = overview(7);
    final v = o.vitals!;
    HealthLog log(String id, TrackerKind kind, Duration ago, {double? value, double? sys, double? dia, required String unit}) => HealthLog(
      id: 'demo:$id',
      kind: kind,
      value: value,
      systolic: sys,
      diastolic: dia,
      unit: unit,
      measuredAt: now.subtract(ago),
      source: ReadingSource.demo,
      sourceName: 'Demo example',
      editable: false,
    );
    return [
      log('bp', TrackerKind.bloodPressure, const Duration(minutes: 40), sys: v.bloodPressure!.systolic, dia: v.bloodPressure!.diastolic, unit: 'mmHg'),
      log('glucose', TrackerKind.bloodGlucose, const Duration(hours: 2), value: v.bloodGlucose!.value, unit: 'mg/dL'),
      log('temp', TrackerKind.bodyTemperature, const Duration(hours: 5), value: v.bodyTemperature!.value, unit: '°C'),
      log('hr', TrackerKind.heartRate, const Duration(hours: 26), value: v.heartRate!.value, unit: 'bpm'),
    ];
  }
}
