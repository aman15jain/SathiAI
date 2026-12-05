import { addDays, dayKey, startOfDay } from '../../common/utils/dateRange';
import { HEALTH_METRICS, HEALTH_METRIC_TYPES, type HealthMetricType } from './healthMetrics';

/**
 * Pure summary of synced health records. Rules that matter:
 *  - A metric with no readings is reported as null / "missing" — never as 0.
 *  - Every value keeps its own measurement time; the sync time is reported separately.
 *  - Daily totals from several sources (e.g. phone + watch both counting steps) are NOT added
 *    together: the largest single-source total is used, to avoid double counting.
 *  - Nothing is classified as normal/abnormal: values are shown as reported.
 */

export interface SummaryRecord {
  metricType: string;
  value: number;
  unit: string;
  startTime: Date;
  endTime: Date;
  sourceName: string | null;
  metadata?: unknown;
}

export interface LatestReading {
  value: number;
  unit: string;
  measuredAt: string;
  startTime: string;
  source: string | null;
}

export interface DailyPoint {
  date: string;
  steps: number | null;
  walkingMinutes: number | null;
  sleepMinutes: number | null;
  avgHeartRate: number | null;
  restingHeartRate: number | null;
  bloodOxygen: number | null;
  activeCalories: number | null;
}

export interface SleepNight {
  start: string;
  end: string;
  totalMinutes: number;
  /** null when the source didn't report that stage (not "0 minutes"). */
  stages: { deep: number | null; light: number | null; rem: number | null; awake: number | null };
  source: string | null;
}

export interface HealthSummary {
  windowDays: number;
  latest: Partial<Record<HealthMetricType, LatestReading>>;
  today: {
    date: string;
    steps: number | null;
    distanceMeters: number | null;
    walkingMinutes: number | null;
    exerciseMinutes: number | null;
    activeCalories: number | null;
    totalCalories: number | null;
    floorsClimbed: number | null;
  };
  heartRateToday: { min: number; max: number; avg: number; readings: number; series: { at: string; bpm: number }[] } | null;
  lastSleep: SleepNight | null;
  daily: DailyPoint[];
  workouts: { type: string; start: string; end: string; minutes: number; source: string | null }[];
  availableMetrics: HealthMetricType[];
  missingMetrics: HealthMetricType[];
}

const round1 = (n: number) => Math.round(n * 10) / 10;

/** Largest single-source total for a day (see header). null when there are no records. */
function dailySum(records: SummaryRecord[]): number | null {
  if (records.length === 0) return null;
  const bySource = new Map<string, number>();
  for (const r of records) bySource.set(r.sourceName ?? '', (bySource.get(r.sourceName ?? '') ?? 0) + r.value);
  return round1(Math.max(...bySource.values()));
}

function avg(records: SummaryRecord[]): number | null {
  if (records.length === 0) return null;
  return round1(records.reduce((s, r) => s + r.value, 0) / records.length);
}

function stageMinutes(records: SummaryRecord[], type: string, start: Date, end: Date): number | null {
  const inside = records.filter((r) => r.metricType === type && r.startTime >= start && r.startTime < end);
  return inside.length === 0 ? null : Math.round(inside.reduce((s, r) => s + r.value, 0));
}

export function computeHealthSummary(records: SummaryRecord[], now: Date, windowDays: number): HealthSummary {
  const sorted = [...records].sort((a, b) => a.endTime.getTime() - b.endTime.getTime());
  const byType = new Map<string, SummaryRecord[]>();
  for (const r of sorted) byType.set(r.metricType, [...(byType.get(r.metricType) ?? []), r]);
  const ofType = (t: HealthMetricType) => byType.get(t) ?? [];
  const onDay = (list: SummaryRecord[], key: string) => list.filter((r) => dayKey(r.startTime) === key);

  const latest: HealthSummary['latest'] = {};
  for (const type of HEALTH_METRIC_TYPES) {
    const list = ofType(type);
    const last = list[list.length - 1];
    if (last) {
      latest[type] = { value: last.value, unit: last.unit, measuredAt: last.endTime.toISOString(), startTime: last.startTime.toISOString(), source: last.sourceName };
    }
  }

  const todayKey = dayKey(now);
  const today: HealthSummary['today'] = {
    date: todayKey,
    steps: dailySum(onDay(ofType('STEPS'), todayKey)),
    distanceMeters: dailySum(onDay(ofType('DISTANCE'), todayKey)),
    walkingMinutes: dailySum(onDay(ofType('WALKING_DURATION'), todayKey)),
    exerciseMinutes: dailySum(onDay(ofType('EXERCISE_DURATION'), todayKey)),
    activeCalories: dailySum(onDay(ofType('ACTIVE_CALORIES'), todayKey)),
    totalCalories: dailySum(onDay(ofType('TOTAL_CALORIES'), todayKey)),
    floorsClimbed: dailySum(onDay(ofType('FLOORS_CLIMBED'), todayKey)),
  };

  const hrToday = onDay(ofType('HEART_RATE'), todayKey);
  const heartRateToday = hrToday.length
    ? {
        min: Math.min(...hrToday.map((r) => r.value)),
        max: Math.max(...hrToday.map((r) => r.value)),
        avg: avg(hrToday)!,
        readings: hrToday.length,
        series: hrToday.slice(-200).map((r) => ({ at: r.endTime.toISOString(), bpm: r.value })),
      }
    : null;

  // Most recent sleep session that ended within the last 36 hours.
  const sessions = ofType('SLEEP_SESSION');
  const recentSession = [...sessions].reverse().find((s) => now.getTime() - s.endTime.getTime() <= 36 * 3_600_000 && s.endTime <= now);
  const sleepRecords = sorted.filter((r) => r.metricType.startsWith('SLEEP_'));
  const lastSleep: SleepNight | null = recentSession
    ? {
        start: recentSession.startTime.toISOString(),
        end: recentSession.endTime.toISOString(),
        totalMinutes: Math.round(recentSession.value),
        stages: {
          deep: stageMinutes(sleepRecords, 'SLEEP_DEEP', recentSession.startTime, recentSession.endTime),
          light: stageMinutes(sleepRecords, 'SLEEP_LIGHT', recentSession.startTime, recentSession.endTime),
          rem: stageMinutes(sleepRecords, 'SLEEP_REM', recentSession.startTime, recentSession.endTime),
          awake: stageMinutes(sleepRecords, 'SLEEP_AWAKE', recentSession.startTime, recentSession.endTime),
        },
        source: recentSession.sourceName,
      }
    : null;

  const daily: DailyPoint[] = [];
  const firstDay = addDays(now, -(windowDays - 1));
  for (let i = 0; i < windowDays; i++) {
    const key = dayKey(addDays(firstDay, i));
    // A night's sleep belongs to the day you wake up.
    const nights = sessions.filter((s) => dayKey(s.endTime) === key);
    daily.push({
      date: key,
      steps: dailySum(onDay(ofType('STEPS'), key)),
      walkingMinutes: dailySum(onDay(ofType('WALKING_DURATION'), key)),
      sleepMinutes: nights.length ? Math.round(nights.reduce((s, n) => s + n.value, 0)) : null,
      avgHeartRate: avg(onDay(ofType('HEART_RATE'), key)),
      restingHeartRate: avg(onDay(ofType('RESTING_HEART_RATE'), key)),
      bloodOxygen: avg(onDay(ofType('BLOOD_OXYGEN'), key)),
      activeCalories: dailySum(onDay(ofType('ACTIVE_CALORIES'), key)),
    });
  }

  const windowStart = startOfDay(firstDay);
  const workouts = ofType('WORKOUT')
    .filter((w) => w.startTime >= windowStart)
    .slice(-20)
    .reverse()
    .map((w) => {
      const meta = (w.metadata ?? {}) as { workoutType?: unknown };
      return {
        type: typeof meta.workoutType === 'string' ? meta.workoutType : 'OTHER',
        start: w.startTime.toISOString(),
        end: w.endTime.toISOString(),
        minutes: Math.round(w.value),
        source: w.sourceName,
      };
    });

  const availableMetrics = HEALTH_METRIC_TYPES.filter((t) => ofType(t).some((r) => r.startTime >= windowStart));
  return {
    windowDays,
    latest,
    today,
    heartRateToday,
    lastSleep,
    daily,
    workouts,
    availableMetrics,
    missingMetrics: HEALTH_METRIC_TYPES.filter((t) => !availableMetrics.includes(t)),
  };
}

export function metricLabel(type: HealthMetricType): string {
  return HEALTH_METRICS[type].label;
}
