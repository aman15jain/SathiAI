/// Pure mapping from what Health Connect / Apple Health returns (via the `health` package) to the
/// records the backend stores. Kept free of the plugin so it can be tested without a device.
///
/// Rules: the platform's record id is kept as externalId (dedupe); every value is converted to the
/// backend's single unit for that metric, and a sample whose unit isn't recognised is dropped
/// rather than guessed; nothing is ever invented — a type the device didn't report is simply absent.
library;

/// One sample as read from the platform (adapter fills this from a HealthDataPoint).
class RawHealthSample {
  const RawHealthSample({
    required this.type,
    required this.value,
    required this.unit,
    required this.from,
    required this.to,
    this.uuid,
    this.sourceName,
    this.device,
    this.workoutType,
  });

  /// HealthDataType name, e.g. "HEART_RATE", "SLEEP_DEEP", "WORKOUT", "STEPS_DAILY_TOTAL".
  final String type;
  final double? value;

  /// HealthDataUnit name, e.g. "BEATS_PER_MINUTE".
  final String unit;
  final DateTime from;
  final DateTime to;
  final String? uuid;
  final String? sourceName;
  final String? device;
  final String? workoutType;
}

/// Backend metric for each platform type, and the platform unit(s) it may arrive in.
const _numeric = <String, (String metric, String unit, Set<String> accepted)>{
  'HEART_RATE': ('HEART_RATE', 'bpm', {'BEATS_PER_MINUTE'}),
  'RESTING_HEART_RATE': ('RESTING_HEART_RATE', 'bpm', {'BEATS_PER_MINUTE'}),
  'HEART_RATE_VARIABILITY_RMSSD': ('HEART_RATE_VARIABILITY', 'ms', {'MILLISECOND'}),
  'HEART_RATE_VARIABILITY_SDNN': ('HEART_RATE_VARIABILITY', 'ms', {'MILLISECOND'}),
  'BLOOD_OXYGEN': ('BLOOD_OXYGEN', '%', {'PERCENT', 'PERCENTAGE'}),
  'BLOOD_PRESSURE_SYSTOLIC': ('BLOOD_PRESSURE_SYSTOLIC', 'mmHg', {'MILLIMETER_OF_MERCURY'}),
  'BLOOD_PRESSURE_DIASTOLIC': ('BLOOD_PRESSURE_DIASTOLIC', 'mmHg', {'MILLIMETER_OF_MERCURY'}),
  'RESPIRATORY_RATE': ('RESPIRATORY_RATE', 'breaths/min', {'RESPIRATIONS_PER_MINUTE'}),
  'BODY_TEMPERATURE': ('BODY_TEMPERATURE', '°C', {'DEGREE_CELSIUS'}),
  'BLOOD_GLUCOSE': ('BLOOD_GLUCOSE', 'mg/dL', {'MILLIGRAM_PER_DECILITER'}),
  'DISTANCE_DELTA': ('DISTANCE', 'm', {'METER'}),
  'DISTANCE_WALKING_RUNNING': ('DISTANCE', 'm', {'METER'}),
  'ACTIVE_ENERGY_BURNED': ('ACTIVE_CALORIES', 'kcal', {'KILOCALORIE'}),
  'TOTAL_CALORIES_BURNED': ('TOTAL_CALORIES', 'kcal', {'KILOCALORIE'}),
  'FLIGHTS_CLIMBED': ('FLOORS_CLIMBED', 'floors', {'COUNT'}),
  'WEIGHT': ('WEIGHT', 'kg', {'KILOGRAM'}),
  'BODY_MASS_INDEX': ('BMI', 'kg/m²', {'NO_UNIT', 'COUNT'}),
  'VO2_MAX': ('VO2_MAX', 'mL/kg/min', {'MILLILITER_PER_KILOGRAM_PER_MINUTE', 'NO_UNIT'}),
  'WATER': ('HYDRATION', 'L', {'LITER'}),
};

/// Sessions measured by their duration in minutes.
const _sessions = <String, String>{
  'SLEEP_SESSION': 'SLEEP_SESSION',
  'SLEEP_DEEP': 'SLEEP_DEEP',
  'SLEEP_LIGHT': 'SLEEP_LIGHT',
  'SLEEP_REM': 'SLEEP_REM',
  'SLEEP_AWAKE': 'SLEEP_AWAKE',
};

/// Which platform types to request for each backend metric (both platforms; unavailable ones are
/// filtered out at run time by the adapter).
const platformTypesForMetric = <String, List<String>>{
  'HEART_RATE': ['HEART_RATE'],
  'RESTING_HEART_RATE': ['RESTING_HEART_RATE'],
  'HEART_RATE_VARIABILITY': ['HEART_RATE_VARIABILITY_RMSSD', 'HEART_RATE_VARIABILITY_SDNN'],
  'BLOOD_OXYGEN': ['BLOOD_OXYGEN'],
  'BLOOD_PRESSURE_SYSTOLIC': ['BLOOD_PRESSURE_SYSTOLIC'],
  'BLOOD_PRESSURE_DIASTOLIC': ['BLOOD_PRESSURE_DIASTOLIC'],
  'RESPIRATORY_RATE': ['RESPIRATORY_RATE'],
  'BODY_TEMPERATURE': ['BODY_TEMPERATURE'],
  'BLOOD_GLUCOSE': ['BLOOD_GLUCOSE'],
  'STEPS': ['STEPS'],
  'DISTANCE': ['DISTANCE_DELTA', 'DISTANCE_WALKING_RUNNING'],
  'WALKING_DURATION': ['WORKOUT'],
  'EXERCISE_DURATION': ['WORKOUT'],
  'ACTIVE_CALORIES': ['ACTIVE_ENERGY_BURNED'],
  'TOTAL_CALORIES': ['TOTAL_CALORIES_BURNED'],
  'FLOORS_CLIMBED': ['FLIGHTS_CLIMBED'],
  'WORKOUT': ['WORKOUT'],
  'SLEEP_SESSION': ['SLEEP_SESSION'],
  'SLEEP_DEEP': ['SLEEP_DEEP'],
  'SLEEP_LIGHT': ['SLEEP_LIGHT'],
  'SLEEP_REM': ['SLEEP_REM'],
  'SLEEP_AWAKE': ['SLEEP_AWAKE'],
  'WEIGHT': ['WEIGHT'],
  'BMI': ['BODY_MASS_INDEX'],
  'VO2_MAX': ['VO2_MAX'],
  'HYDRATION': ['WATER'],
};

double _round(double v, [int dp = 2]) {
  final f = [1, 10, 100, 1000][dp];
  return (v * f).roundToDouble() / f;
}

Map<String, dynamic> _record(String metric, double value, String unit, RawHealthSample s, {String? idSuffix, bool aggregate = false, Map<String, dynamic>? metadata}) => {
  'metricType': metric,
  'value': value,
  'unit': unit,
  'startTime': s.from.toUtc().toIso8601String(),
  'endTime': s.to.toUtc().toIso8601String(),
  'sourceName': s.sourceName,
  'sourceDevice': s.device,
  'externalId': s.uuid == null ? null : (idSuffix == null ? s.uuid : '${s.uuid}:$idSuffix'),
  if (aggregate) 'aggregate': true,
  'metadata': ?metadata,
};

/// Converts platform samples into backend sync records, keeping only [granted] metrics.
List<Map<String, dynamic>> mapSamplesToRecords(Iterable<RawHealthSample> samples, Set<String> granted) {
  final out = <Map<String, dynamic>>[];
  for (final s in samples) {
    final minutes = _round(s.to.difference(s.from).inSeconds / 60, 1);

    if (s.type == 'STEPS_DAILY_TOTAL') {
      if (granted.contains('STEPS') && s.value != null) out.add(_record('STEPS', s.value!.roundToDouble(), 'count', s, aggregate: true));
      continue;
    }
    if (s.type == 'WORKOUT') {
      final type = (s.workoutType ?? 'OTHER').toUpperCase();
      if (granted.contains('WORKOUT')) out.add(_record('WORKOUT', minutes, 'min', s, metadata: {'workoutType': type}));
      if (granted.contains('EXERCISE_DURATION')) out.add(_record('EXERCISE_DURATION', minutes, 'min', s, idSuffix: 'exercise'));
      if (granted.contains('WALKING_DURATION') && type.contains('WALKING')) out.add(_record('WALKING_DURATION', minutes, 'min', s, idSuffix: 'walking'));
      continue;
    }
    final session = _sessions[s.type];
    if (session != null) {
      if (granted.contains(session) && minutes > 0) out.add(_record(session, minutes, 'min', s));
      continue;
    }
    final spec = _numeric[s.type];
    if (spec == null || s.value == null || !granted.contains(spec.$1)) continue;
    if (!spec.$3.contains(s.unit)) continue; // unknown unit: drop rather than guess
    var value = s.value!;
    // Apple Health reports SpO2 as a fraction (0.97); Health Connect as a percentage (97).
    if (spec.$1 == 'BLOOD_OXYGEN' && value <= 1.0) value = value * 100;
    out.add(_record(spec.$1, _round(value), spec.$2, s));
  }
  return out;
}
