/// Wearable health data as the Node backend reports it. The app displays these values as
/// recorded — it never computes or judges a health reading. A missing value is null and is shown
/// as "Not available from connected device", never as 0.
library;

const notAvailableText = 'Not available from connected device';

DateTime? _date(Object? v) => v == null ? null : DateTime.parse(v as String).toLocal();
double? _num(Object? v) => (v as num?)?.toDouble();

class MetricInfo {
  const MetricInfo({required this.type, required this.label, required this.unit, required this.category});
  final String type;
  final String label;
  final String unit;
  final String category;

  factory MetricInfo.fromJson(Map<String, dynamic> j) =>
      MetricInfo(type: j['type'] as String, label: j['label'] as String, unit: j['unit'] as String, category: j['category'] as String);
}

class WearableConnection {
  const WearableConnection({
    required this.platform,
    required this.status,
    required this.grantedMetrics,
    required this.lastSyncStatus,
    this.lastSyncAt,
    this.lastSyncError,
    this.sourceNames = const [],
  });

  final String platform;
  final String status;
  final List<String> grantedMetrics;
  final DateTime? lastSyncAt;
  final String lastSyncStatus;
  final String? lastSyncError;
  final List<String> sourceNames;

  bool get isConnected => status == 'CONNECTED';

  String get platformLabel => switch (platform) {
    'HEALTH_CONNECT' => 'Health Connect',
    'APPLE_HEALTH' => 'Apple Health',
    _ => 'Demo source',
  };

  factory WearableConnection.fromJson(Map<String, dynamic> j) => WearableConnection(
    platform: j['platform'] as String,
    status: j['status'] as String,
    grantedMetrics: ((j['grantedMetrics'] as List?) ?? const []).cast<String>(),
    lastSyncAt: _date(j['lastSyncAt']),
    lastSyncStatus: j['lastSyncStatus'] as String? ?? 'NEVER',
    lastSyncError: j['lastSyncError'] as String?,
    sourceNames: ((j['sourceNames'] as List?) ?? const []).cast<String>(),
  );
}

class WearableStatus {
  const WearableStatus({required this.demoMode, required this.connections, required this.shareWithCaregivers, required this.metrics, this.demoLabel});

  final bool demoMode;
  final String? demoLabel;
  final List<WearableConnection> connections;
  final bool shareWithCaregivers;
  final List<MetricInfo> metrics;

  WearableConnection? get activeConnection {
    for (final c in connections) {
      if (c.isConnected) return c;
    }
    return null;
  }

  factory WearableStatus.fromJson(Map<String, dynamic> j) => WearableStatus(
    demoMode: j['demoMode'] as bool? ?? false,
    demoLabel: j['demoLabel'] as String?,
    connections: ((j['connections'] as List?) ?? const []).map((e) => WearableConnection.fromJson(e as Map<String, dynamic>)).toList(),
    shareWithCaregivers: j['shareWithCaregivers'] as bool? ?? false,
    metrics: ((j['metrics'] as List?) ?? const []).map((e) => MetricInfo.fromJson(e as Map<String, dynamic>)).toList(),
  );
}

class LatestReading {
  const LatestReading({required this.value, required this.unit, required this.measuredAt, this.source});
  final double value;
  final String unit;

  /// When the device measured it — shown separately from the last sync time.
  final DateTime measuredAt;
  final String? source;

  factory LatestReading.fromJson(Map<String, dynamic> j) =>
      LatestReading(value: _num(j['value'])!, unit: j['unit'] as String, measuredAt: _date(j['measuredAt'])!, source: j['source'] as String?);
}

class DailyHealthPoint {
  const DailyHealthPoint({required this.date, this.steps, this.walkingMinutes, this.sleepMinutes, this.avgHeartRate, this.restingHeartRate, this.bloodOxygen});
  final String date;
  final double? steps;
  final double? walkingMinutes;
  final double? sleepMinutes;
  final double? avgHeartRate;
  final double? restingHeartRate;
  final double? bloodOxygen;

  factory DailyHealthPoint.fromJson(Map<String, dynamic> j) => DailyHealthPoint(
    date: j['date'] as String,
    steps: _num(j['steps']),
    walkingMinutes: _num(j['walkingMinutes']),
    sleepMinutes: _num(j['sleepMinutes']),
    avgHeartRate: _num(j['avgHeartRate']),
    restingHeartRate: _num(j['restingHeartRate']),
    bloodOxygen: _num(j['bloodOxygen']),
  );
}

class SleepNight {
  const SleepNight({required this.start, required this.end, required this.totalMinutes, this.deep, this.light, this.rem, this.awake, this.source});
  final DateTime start;
  final DateTime end;
  final int totalMinutes;

  /// null = the source did not report that stage.
  final int? deep;
  final int? light;
  final int? rem;
  final int? awake;
  final String? source;

  factory SleepNight.fromJson(Map<String, dynamic> j) {
    final stages = (j['stages'] as Map<String, dynamic>?) ?? const {};
    return SleepNight(
      start: _date(j['start'])!,
      end: _date(j['end'])!,
      totalMinutes: (j['totalMinutes'] as num).round(),
      deep: (stages['deep'] as num?)?.round(),
      light: (stages['light'] as num?)?.round(),
      rem: (stages['rem'] as num?)?.round(),
      awake: (stages['awake'] as num?)?.round(),
      source: j['source'] as String?,
    );
  }
}

class Workout {
  const Workout({required this.type, required this.start, required this.minutes, this.source});
  final String type;
  final DateTime start;
  final int minutes;
  final String? source;

  factory Workout.fromJson(Map<String, dynamic> j) =>
      Workout(type: j['type'] as String, start: _date(j['start'])!, minutes: (j['minutes'] as num).round(), source: j['source'] as String?);
}

class HeartRateToday {
  const HeartRateToday({required this.min, required this.max, required this.avg, required this.readings, required this.series});
  final double min;
  final double max;
  final double avg;
  final int readings;
  final List<({DateTime at, double bpm})> series;

  factory HeartRateToday.fromJson(Map<String, dynamic> j) => HeartRateToday(
    min: _num(j['min'])!,
    max: _num(j['max'])!,
    avg: _num(j['avg'])!,
    readings: j['readings'] as int,
    series: ((j['series'] as List?) ?? const []).map((e) => (at: _date((e as Map)['at'])!, bpm: _num(e['bpm'])!)).toList(),
  );
}

class HealthSummary {
  const HealthSummary({
    required this.windowDays,
    required this.latest,
    required this.today,
    required this.daily,
    required this.workouts,
    required this.availableMetrics,
    required this.missingMetrics,
    required this.demoMode,
    required this.connections,
    this.demoLabel,
    this.heartRateToday,
    this.lastSleep,
    this.lastSyncAt,
  });

  final int windowDays;
  final Map<String, LatestReading> latest;
  final Map<String, double?> today;
  final HeartRateToday? heartRateToday;
  final SleepNight? lastSleep;
  final List<DailyHealthPoint> daily;
  final List<Workout> workouts;
  final List<String> availableMetrics;
  final List<String> missingMetrics;
  final bool demoMode;
  final String? demoLabel;
  final List<WearableConnection> connections;
  final DateTime? lastSyncAt;

  factory HealthSummary.fromJson(Map<String, dynamic> j) {
    final today = (j['today'] as Map<String, dynamic>?) ?? const {};
    return HealthSummary(
      windowDays: j['windowDays'] as int,
      latest: ((j['latest'] as Map<String, dynamic>?) ?? const {}).map((k, v) => MapEntry(k, LatestReading.fromJson(v as Map<String, dynamic>))),
      today: {for (final e in today.entries) if (e.key != 'date') e.key: _num(e.value)},
      heartRateToday: j['heartRateToday'] == null ? null : HeartRateToday.fromJson(j['heartRateToday'] as Map<String, dynamic>),
      lastSleep: j['lastSleep'] == null ? null : SleepNight.fromJson(j['lastSleep'] as Map<String, dynamic>),
      daily: ((j['daily'] as List?) ?? const []).map((e) => DailyHealthPoint.fromJson(e as Map<String, dynamic>)).toList(),
      workouts: ((j['workouts'] as List?) ?? const []).map((e) => Workout.fromJson(e as Map<String, dynamic>)).toList(),
      availableMetrics: ((j['availableMetrics'] as List?) ?? const []).cast<String>(),
      missingMetrics: ((j['missingMetrics'] as List?) ?? const []).cast<String>(),
      demoMode: j['demoMode'] as bool? ?? false,
      demoLabel: j['demoLabel'] as String?,
      connections: ((j['connections'] as List?) ?? const []).map((e) => WearableConnection.fromJson(e as Map<String, dynamic>)).toList(),
      lastSyncAt: _date(j['lastSyncAt']),
    );
  }
}

class MetricRecord {
  const MetricRecord({required this.value, required this.unit, required this.start, required this.end, this.source, this.device});
  final double value;
  final String unit;
  final DateTime start;
  final DateTime end;
  final String? source;
  final String? device;

  factory MetricRecord.fromJson(Map<String, dynamic> j) => MetricRecord(
    value: _num(j['value'])!,
    unit: j['unit'] as String,
    start: _date(j['startTime'])!,
    end: _date(j['endTime'])!,
    source: j['source'] as String?,
    device: j['device'] as String?,
  );
}

class MetricHistory {
  const MetricHistory({required this.metric, required this.label, required this.unit, required this.records, required this.demoMode});
  final String metric;
  final String label;
  final String unit;
  final List<MetricRecord> records;
  final bool demoMode;

  factory MetricHistory.fromJson(Map<String, dynamic> j) => MetricHistory(
    metric: j['metric'] as String,
    label: j['label'] as String,
    unit: j['unit'] as String,
    demoMode: j['demoMode'] as bool? ?? false,
    records: ((j['records'] as List?) ?? const []).map((e) => MetricRecord.fromJson(e as Map<String, dynamic>)).toList(),
  );
}
