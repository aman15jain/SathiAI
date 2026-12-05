/**
 * The health metrics SathiAI can store, with the ONE unit each is stored in (the app converts
 * before syncing, the server rejects anything else so units are never mixed) and how a day of
 * readings is summarised. Values are shown as reported — the app never classifies a reading as
 * normal/abnormal or safe.
 */

export type MetricCategory = 'HEART' | 'ACTIVITY' | 'SLEEP' | 'VITALS' | 'BODY';
/** sum: daily total (steps). avg: averaged over the day (heart rate). session: a timed session. */
export type MetricAggregation = 'sum' | 'avg' | 'session';

export interface MetricDefinition {
  label: string;
  unit: string;
  category: MetricCategory;
  aggregation: MetricAggregation;
}

export const HEALTH_METRICS = {
  HEART_RATE: { label: 'Heart rate', unit: 'bpm', category: 'HEART', aggregation: 'avg' },
  RESTING_HEART_RATE: { label: 'Resting heart rate', unit: 'bpm', category: 'HEART', aggregation: 'avg' },
  HEART_RATE_VARIABILITY: { label: 'Heart rate variability', unit: 'ms', category: 'HEART', aggregation: 'avg' },
  BLOOD_OXYGEN: { label: 'Blood oxygen (SpO2)', unit: '%', category: 'VITALS', aggregation: 'avg' },
  BLOOD_PRESSURE_SYSTOLIC: { label: 'Blood pressure (systolic)', unit: 'mmHg', category: 'VITALS', aggregation: 'avg' },
  BLOOD_PRESSURE_DIASTOLIC: { label: 'Blood pressure (diastolic)', unit: 'mmHg', category: 'VITALS', aggregation: 'avg' },
  RESPIRATORY_RATE: { label: 'Respiratory rate', unit: 'breaths/min', category: 'VITALS', aggregation: 'avg' },
  BODY_TEMPERATURE: { label: 'Body temperature', unit: '°C', category: 'VITALS', aggregation: 'avg' },
  BLOOD_GLUCOSE: { label: 'Blood glucose', unit: 'mg/dL', category: 'VITALS', aggregation: 'avg' },
  STEPS: { label: 'Steps', unit: 'count', category: 'ACTIVITY', aggregation: 'sum' },
  DISTANCE: { label: 'Walking & running distance', unit: 'm', category: 'ACTIVITY', aggregation: 'sum' },
  WALKING_DURATION: { label: 'Walking time', unit: 'min', category: 'ACTIVITY', aggregation: 'sum' },
  EXERCISE_DURATION: { label: 'Exercise time', unit: 'min', category: 'ACTIVITY', aggregation: 'sum' },
  ACTIVE_CALORIES: { label: 'Active calories', unit: 'kcal', category: 'ACTIVITY', aggregation: 'sum' },
  TOTAL_CALORIES: { label: 'Total calories', unit: 'kcal', category: 'ACTIVITY', aggregation: 'sum' },
  FLOORS_CLIMBED: { label: 'Floors climbed', unit: 'floors', category: 'ACTIVITY', aggregation: 'sum' },
  WORKOUT: { label: 'Workouts', unit: 'min', category: 'ACTIVITY', aggregation: 'session' },
  SLEEP_SESSION: { label: 'Sleep', unit: 'min', category: 'SLEEP', aggregation: 'session' },
  SLEEP_DEEP: { label: 'Deep sleep', unit: 'min', category: 'SLEEP', aggregation: 'session' },
  SLEEP_LIGHT: { label: 'Light sleep', unit: 'min', category: 'SLEEP', aggregation: 'session' },
  SLEEP_REM: { label: 'REM sleep', unit: 'min', category: 'SLEEP', aggregation: 'session' },
  SLEEP_AWAKE: { label: 'Awake during sleep', unit: 'min', category: 'SLEEP', aggregation: 'session' },
  WEIGHT: { label: 'Weight', unit: 'kg', category: 'BODY', aggregation: 'avg' },
  BMI: { label: 'BMI', unit: 'kg/m²', category: 'BODY', aggregation: 'avg' },
  VO2_MAX: { label: 'VO2 max', unit: 'mL/kg/min', category: 'BODY', aggregation: 'avg' },
  HYDRATION: { label: 'Water intake', unit: 'L', category: 'BODY', aggregation: 'sum' },
} as const satisfies Record<string, MetricDefinition>;

export type HealthMetricType = keyof typeof HEALTH_METRICS;
export const HEALTH_METRIC_TYPES = Object.keys(HEALTH_METRICS) as HealthMetricType[];

export function isHealthMetricType(value: string): value is HealthMetricType {
  return Object.prototype.hasOwnProperty.call(HEALTH_METRICS, value);
}

/** Message shown for a metric with no readings — never shown as a zero. */
export const NOT_AVAILABLE = 'Not available from connected device';
