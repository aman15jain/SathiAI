import { addDays, dayKey } from '../../common/utils/dateRange';
import { HEALTH_METRICS, type HealthMetricType } from './healthMetrics';

/**
 * DEMO ONLY — synthetic, deterministic health records so the wearable feature can be shown
 * without a smartwatch. Every record is clearly marked (origin DEMO, source "SathiAI Demo Watch
 * (synthetic)", metadata.demo = true) and is only ever created by the demo endpoints, which exist
 * only when WEARABLE_DEMO_MODE=true outside production. These are NOT real readings.
 *
 * Deterministic: the same elder and day always produce the same values, so reloading is
 * idempotent. Nothing is generated for the future. Blood glucose, body temperature and water
 * intake are deliberately never generated, to show how missing metrics are displayed.
 */

export const DEMO_SOURCE = 'SathiAI Demo Watch (synthetic)';
export const DEMO_DEVICE = 'Demo device — not a real reading';
export const DEMO_HISTORY_DAYS = 90;

export interface DemoRecord {
  metricType: HealthMetricType;
  value: number;
  unit: string;
  startTime: Date;
  endTime: Date;
  dedupeKey: string;
  metadata: Record<string, unknown>;
}

function hashSeed(text: string): number {
  let h = 2166136261;
  for (let i = 0; i < text.length; i++) {
    h ^= text.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return h >>> 0;
}

/** mulberry32: small deterministic PRNG. */
function rng(seed: number) {
  let a = seed;
  return () => {
    a = (a + 0x6d2b79f5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

const MIN = 60_000;

export function generateDemoRecords(elderId: string, now: Date, days = DEMO_HISTORY_DAYS): DemoRecord[] {
  const out: DemoRecord[] = [];
  const add = (metricType: HealthMetricType, value: number, start: Date, end: Date, key: string, metadata: Record<string, unknown> = {}) => {
    if (end.getTime() > now.getTime() || start.getTime() > now.getTime()) return; // never in the future
    out.push({ metricType, value, unit: HEALTH_METRICS[metricType].unit, startTime: start, endTime: end, dedupeKey: `demo:${metricType}:${key}`, metadata: { demo: true, ...metadata } });
  };

  for (let d = days - 1; d >= 0; d--) {
    const dayStart = addDays(now, -d); // local (IST) midnight
    const key = dayKey(dayStart);
    const r = rng(hashSeed(`${elderId}:${key}`));
    const at = (minutes: number) => new Date(dayStart.getTime() + minutes * MIN);
    const weekend = [0, 6].includes(new Date(`${key}T12:00:00Z`).getUTCDay());
    const recent = d < 7;

    // --- sleep: the night ending this morning (from ~22:30 the previous evening) ---
    const bed = at(-90 + Math.round((r() - 0.5) * 60)); // 22:00–23:00 previous day
    const sleepMinutes = Math.round(390 + (r() - 0.5) * 90); // ~5.75–7.25 h
    const wake = new Date(bed.getTime() + sleepMinutes * MIN);
    add('SLEEP_SESSION', sleepMinutes, bed, wake, `${key}`);
    let cursor = bed.getTime();
    let cycle = 0;
    while (cursor < wake.getTime() - 20 * MIN) {
      const deep = Math.max(5, Math.round(22 - cycle * 4 + (r() - 0.5) * 6));
      const segments: [HealthMetricType, number][] = [
        ['SLEEP_LIGHT', Math.round(40 + (r() - 0.5) * 10)],
        ['SLEEP_DEEP', deep],
        ['SLEEP_REM', Math.round(14 + cycle * 4 + (r() - 0.5) * 6)],
        ['SLEEP_AWAKE', Math.round(2 + r() * 6)],
      ];
      for (const [stage, mins] of segments) {
        const end = Math.min(cursor + mins * MIN, wake.getTime());
        if (end <= cursor) break;
        add(stage, Math.round((end - cursor) / MIN), new Date(cursor), new Date(end), `${key}:${cycle}`);
        cursor = end;
      }
      cycle++;
    }
    add('RESPIRATORY_RATE', Math.round((14 + r() * 2.5) * 10) / 10, new Date(wake.getTime() - 60 * MIN), new Date(wake.getTime() - 60 * MIN), key);
    add('HEART_RATE_VARIABILITY', Math.round(32 + (r() - 0.5) * 16), new Date(wake.getTime() - 30 * MIN), new Date(wake.getTime() - 30 * MIN), key);
    add('RESTING_HEART_RATE', Math.round(61 + (r() - 0.5) * 6), at(7 * 60), at(7 * 60), key);

    // --- heart rate samples: every 15 min (recent days) or hourly (older), 06:00–22:00 ---
    const step = recent ? 15 : 60;
    for (let m = 6 * 60; m <= 22 * 60; m += step) {
      const walking = m >= 8 * 60 && m < 8 * 60 + 40;
      const base = walking ? 96 : 72 + 6 * Math.sin((m / 60 - 9) / 3);
      add('HEART_RATE', Math.round(base + (r() - 0.5) * 8), at(m), at(m), `${key}:${m}`);
    }
    for (const m of [7 * 60 + 10, 12 * 60 + 30, 18 * 60, 21 * 60 + 45]) {
      add('BLOOD_OXYGEN', Math.round(95.5 + r() * 2.5), at(m), at(m), `${key}:${m}`);
    }

    // --- activity: daily totals up to the current time (today is partial) ---
    const dayEnd = at(24 * 60);
    const totalEnd = dayEnd.getTime() > now.getTime() ? now : dayEnd;
    const fraction = Math.max(0, Math.min(1, (totalEnd.getTime() - dayStart.getTime()) / (24 * 60 * MIN)));
    const fullSteps = Math.round((weekend ? 3200 : 4800) + (r() - 0.5) * 2600);
    const steps = Math.round(fullSteps * Math.min(1, fraction * 1.25));
    if (steps > 0) {
      add('STEPS', steps, dayStart, totalEnd, key);
      add('DISTANCE', Math.round(steps * 0.62), dayStart, totalEnd, key);
      add('WALKING_DURATION', Math.round(steps / 95), dayStart, totalEnd, key);
      add('ACTIVE_CALORIES', Math.round(steps * 0.038), dayStart, totalEnd, key);
      add('TOTAL_CALORIES', Math.round(1450 * fraction + steps * 0.038), dayStart, totalEnd, key);
      add('FLOORS_CLIMBED', Math.round(2 + r() * 6 * fraction), dayStart, totalEnd, key);
    }
    if (r() < 0.8) {
      const minutes = Math.round(30 + r() * 15);
      add('WORKOUT', minutes, at(8 * 60), at(8 * 60 + minutes), key, { workoutType: 'WALKING' });
      add('EXERCISE_DURATION', minutes, at(8 * 60), at(8 * 60 + minutes), key);
    }

    // --- daily vitals (overnight respiratory rate, morning temperature, fasting + post-lunch glucose, water) ---
    add('RESPIRATORY_RATE', Math.round(15 + (r() - 0.5) * 3), new Date(wake.getTime() - 60 * MIN), new Date(wake.getTime() - 60 * MIN), key);
    add('BODY_TEMPERATURE', Math.round((36.6 + (r() - 0.5) * 0.5) * 10) / 10, at(7 * 60 + 15), at(7 * 60 + 15), key);
    add('BLOOD_GLUCOSE', Math.round(105 + (r() - 0.5) * 20), at(7 * 60 + 20), at(7 * 60 + 20), `${key}:fasting`, { mealRelation: 'FASTING' });
    add('BLOOD_GLUCOSE', Math.round(150 + (r() - 0.5) * 30), at(14 * 60 + 30), at(14 * 60 + 30), `${key}:post-meal`, { mealRelation: 'AFTER_MEAL' });
    add('HYDRATION', Math.round((1.6 + r() * 0.6) * 10) / 10, dayStart, at(21 * 60), key);

    // --- occasional measurements ---
    if (d % 3 === 0) {
      add('BLOOD_PRESSURE_SYSTOLIC', Math.round(128 + (r() - 0.5) * 14), at(9 * 60), at(9 * 60), key);
      add('BLOOD_PRESSURE_DIASTOLIC', Math.round(80 + (r() - 0.5) * 10), at(9 * 60), at(9 * 60), key);
    }
    if (d % 7 === 0) {
      const weight = Math.round((68 + (r() - 0.5) * 1.2) * 10) / 10;
      add('WEIGHT', weight, at(7 * 60 + 30), at(7 * 60 + 30), key);
      add('BMI', Math.round((weight / (1.62 * 1.62)) * 10) / 10, at(7 * 60 + 30), at(7 * 60 + 30), key);
      add('VO2_MAX', Math.round((26 + (r() - 0.5) * 2) * 10) / 10, at(8 * 60 + 45), at(8 * 60 + 45), key);
    }
  }
  return out;
}
