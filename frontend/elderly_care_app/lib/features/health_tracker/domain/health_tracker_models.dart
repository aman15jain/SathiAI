/// Health Tracker data as the backend (`/api/health-tracker`) returns it.
///
/// Readings are shown exactly as recorded: nothing here classifies a value as normal or
/// abnormal, and a missing reading is `null`, never 0. Temperature is stored in °C on the
/// server; the screen shows °F (the design) and converts with [celsiusToFahrenheit].
library;

enum TrackerKind {
  bloodPressure('BLOOD_PRESSURE'),
  bloodGlucose('BLOOD_GLUCOSE'),
  heartRate('HEART_RATE'),
  bodyTemperature('BODY_TEMPERATURE'),
  bloodOxygen('BLOOD_OXYGEN');

  const TrackerKind(this.api);
  final String api;

  static TrackerKind fromApi(String value) => TrackerKind.values.firstWhere((k) => k.api == value, orElse: () => TrackerKind.heartRate);
}

/// Where a reading came from. Demo readings are synthetic and always labelled as such.
enum ReadingSource {
  manual,
  device,
  demo;

  static ReadingSource fromApi(String? value) => switch (value) {
    'MANUAL' => ReadingSource.manual,
    'DEMO' => ReadingSource.demo,
    _ => ReadingSource.device,
  };
}

double celsiusToFahrenheit(double c) => c * 9 / 5 + 32;
double fahrenheitToCelsius(double f) => (f - 32) * 5 / 9;

double? _num(Object? v) => v is num ? v.toDouble() : null;
DateTime? _time(Object? v) => v is String ? DateTime.parse(v).toLocal() : null;

class Reading {
  const Reading({required this.value, required this.unit, required this.measuredAt, required this.source, this.sourceName});

  final double value;
  final String unit;
  final DateTime measuredAt;
  final ReadingSource source;
  final String? sourceName;

  static Reading? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    return Reading(
      value: _num(json['value'])!,
      unit: json['unit'] as String,
      measuredAt: _time(json['measuredAt'])!,
      source: ReadingSource.fromApi(json['source'] as String?),
      sourceName: json['sourceName'] as String?,
    );
  }
}

class BloodPressureReading {
  const BloodPressureReading({required this.systolic, required this.diastolic, required this.measuredAt, required this.source, this.sourceName});

  final double systolic;
  final double diastolic;
  final DateTime measuredAt;
  final ReadingSource source;
  final String? sourceName;

  static BloodPressureReading? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    return BloodPressureReading(
      systolic: _num(json['systolic'])!,
      diastolic: _num(json['diastolic'])!,
      measuredAt: _time(json['measuredAt'])!,
      source: ReadingSource.fromApi(json['source'] as String?),
      sourceName: json['sourceName'] as String?,
    );
  }
}

/// The latest reading of each vital: the newest of the device and hand-typed readings.
class TrackerVitals {
  const TrackerVitals({this.bloodPressure, this.bloodGlucose, this.heartRate, this.bodyTemperature, this.bloodOxygen});

  final BloodPressureReading? bloodPressure;
  final Reading? bloodGlucose;
  final Reading? heartRate;
  final Reading? bodyTemperature;
  final Reading? bloodOxygen;

  factory TrackerVitals.fromJson(Map<String, dynamic> json) => TrackerVitals(
    bloodPressure: BloodPressureReading.fromJson(json['bloodPressure']),
    bloodGlucose: Reading.fromJson(json['bloodGlucose']),
    heartRate: Reading.fromJson(json['heartRate']),
    bodyTemperature: Reading.fromJson(json['bodyTemperature']),
    bloodOxygen: Reading.fromJson(json['bloodOxygen']),
  );
}

/// One day of a trend: the day's average, or null when nothing was recorded that day.
class TrendPoint {
  const TrendPoint(this.date, this.value, [this.second]);

  final DateTime date;
  final double? value;

  /// Blood pressure only: the diastolic average (value is systolic).
  final double? second;
}

class TrackerTrends {
  const TrackerTrends({required this.bloodPressure, required this.bloodGlucose, required this.heartRate, required this.bodyTemperature});

  final List<TrendPoint> bloodPressure;
  final List<TrendPoint> bloodGlucose;
  final List<TrendPoint> heartRate;
  final List<TrendPoint> bodyTemperature;

  List<TrendPoint> of(TrackerKind kind) => switch (kind) {
    TrackerKind.bloodPressure => bloodPressure,
    TrackerKind.bloodGlucose => bloodGlucose,
    TrackerKind.heartRate => heartRate,
    TrackerKind.bodyTemperature => bodyTemperature,
    TrackerKind.bloodOxygen => const [],
  };

  static DateTime _day(Object? v) {
    final p = (v as String).split('-').map(int.parse).toList();
    return DateTime(p[0], p[1], p[2]);
  }

  static List<TrendPoint> _series(Object? list) => [
    for (final e in (list as List? ?? const []).cast<Map<String, dynamic>>()) TrendPoint(_day(e['date']), _num(e['value'])),
  ];

  factory TrackerTrends.fromJson(Map<String, dynamic> json) => TrackerTrends(
    bloodPressure: [
      for (final e in (json['bloodPressure'] as List? ?? const []).cast<Map<String, dynamic>>())
        TrendPoint(_day(e['date']), _num(e['systolic']), _num(e['diastolic'])),
    ],
    bloodGlucose: _series(json['bloodGlucose']),
    heartRate: _series(json['heartRate']),
    bodyTemperature: _series(json['bodyTemperature']),
  );
}

/// What the connected watch (or, in demo mode, the labelled demo watch) reported.
class SmartwatchSnapshot {
  const SmartwatchSnapshot({this.heartRate, this.bloodOxygen, this.steps, this.walkingMinutes, this.sleepMinutes, this.sleepEndedAt});

  final Reading? heartRate;
  final Reading? bloodOxygen;
  final double? steps;
  final double? walkingMinutes;
  final double? sleepMinutes;
  final DateTime? sleepEndedAt;

  bool get isEmpty => heartRate == null && bloodOxygen == null && steps == null && walkingMinutes == null && sleepMinutes == null;

  factory SmartwatchSnapshot.fromJson(Map<String, dynamic> json) => SmartwatchSnapshot(
    heartRate: Reading.fromJson(json['heartRate']),
    bloodOxygen: Reading.fromJson(json['bloodOxygen']),
    steps: _num(json['steps']),
    walkingMinutes: _num(json['walkingMinutes']),
    sleepMinutes: _num(json['sleepMinutes']),
    sleepEndedAt: _time(json['sleepEndedAt']),
  );
}

class TrackerElder {
  const TrackerElder({required this.id, this.name, this.age, this.photoUpdatedAt});

  final String id;
  final String? name;
  final int? age;
  final DateTime? photoUpdatedAt;
}

class TrackerOverview {
  const TrackerOverview({
    required this.elder,
    required this.canView,
    required this.canAdd,
    required this.days,
    required this.demoMode,
    required this.wearableConnected,
    this.notSharedReason,
    this.demoLabel,
    this.lastSyncAt,
    this.vitals,
    this.trends,
    this.smartwatch,
  });

  final TrackerElder elder;

  /// False when a caregiver is linked but the elder has not chosen to share health readings.
  final bool canView;
  final bool canAdd;
  final String? notSharedReason;
  final int days;
  final bool demoMode;
  final String? demoLabel;
  final bool wearableConnected;
  final DateTime? lastSyncAt;
  final TrackerVitals? vitals;
  final TrackerTrends? trends;
  final SmartwatchSnapshot? smartwatch;

  factory TrackerOverview.fromJson(Map<String, dynamic> json) {
    final elder = json['elder'] as Map<String, dynamic>;
    final access = json['access'] as Map<String, dynamic>;
    final wearable = json['wearable'] as Map<String, dynamic>? ?? const {};
    return TrackerOverview(
      elder: TrackerElder(
        id: elder['id'] as String,
        name: elder['name'] as String?,
        age: (elder['age'] as num?)?.toInt(),
        photoUpdatedAt: _time(elder['photoUpdatedAt']),
      ),
      canView: access['canView'] as bool? ?? false,
      canAdd: access['canAdd'] as bool? ?? false,
      notSharedReason: access['reason'] as String?,
      days: (json['days'] as num?)?.toInt() ?? 7,
      demoMode: json['demoMode'] as bool? ?? false,
      demoLabel: json['demoLabel'] as String?,
      wearableConnected: wearable['connected'] as bool? ?? false,
      lastSyncAt: _time(wearable['lastSyncAt']),
      vitals: json['vitals'] is Map<String, dynamic> ? TrackerVitals.fromJson(json['vitals'] as Map<String, dynamic>) : null,
      trends: json['trends'] is Map<String, dynamic> ? TrackerTrends.fromJson(json['trends'] as Map<String, dynamic>) : null,
      smartwatch: json['smartwatch'] is Map<String, dynamic> ? SmartwatchSnapshot.fromJson(json['smartwatch'] as Map<String, dynamic>) : null,
    );
  }
}

class LogAuthor {
  const LogAuthor({required this.id, this.name, required this.isCaregiver});

  final String id;
  final String? name;
  final bool isCaregiver;
}

/// One entry in Recent Health Logs. Device readings are listed but never [editable].
class HealthLog {
  const HealthLog({
    required this.id,
    required this.kind,
    required this.unit,
    required this.measuredAt,
    required this.source,
    required this.editable,
    this.value,
    this.systolic,
    this.diastolic,
    this.sourceName,
    this.note,
    this.enteredBy,
  });

  final String id;
  final TrackerKind kind;
  final double? value;
  final double? systolic;
  final double? diastolic;
  final String unit;
  final DateTime measuredAt;
  final ReadingSource source;
  final String? sourceName;
  final String? note;
  final LogAuthor? enteredBy;
  final bool editable;

  factory HealthLog.fromJson(Map<String, dynamic> json) {
    final by = json['enteredBy'];
    return HealthLog(
      id: json['id'] as String,
      kind: TrackerKind.fromApi(json['kind'] as String),
      value: _num(json['value']),
      systolic: _num(json['systolic']),
      diastolic: _num(json['diastolic']),
      unit: json['unit'] as String,
      measuredAt: _time(json['measuredAt'])!,
      source: ReadingSource.fromApi(json['source'] as String?),
      sourceName: json['sourceName'] as String?,
      note: json['note'] as String?,
      enteredBy: by is Map<String, dynamic> ? LogAuthor(id: by['id'] as String, name: by['name'] as String?, isCaregiver: by['role'] == 'CAREGIVER') : null,
      editable: json['editable'] as bool? ?? false,
    );
  }
}

class HealthLogPage {
  const HealthLogPage(this.logs, this.hasMore);

  final List<HealthLog> logs;
  final bool hasMore;
}

/// What the add / edit form sends. Temperature is in °C here (the form converts from °F).
class HealthEntryDraft {
  const HealthEntryDraft({required this.kind, required this.measuredAt, this.value, this.systolic, this.diastolic, this.note});

  final TrackerKind kind;
  final double? value;
  final double? systolic;
  final double? diastolic;
  final DateTime measuredAt;
  final String? note;

  Map<String, dynamic> toJson({bool includeKind = true}) => {
    if (includeKind) 'kind': kind.api,
    if (kind == TrackerKind.bloodPressure) ...{'systolic': systolic, 'diastolic': diastolic} else 'value': value,
    'measuredAt': measuredAt.toUtc().toIso8601String(),
    'note': (note?.trim().isEmpty ?? true) ? null : note!.trim(),
  };
}
