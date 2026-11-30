import { addDays, dayKey } from '../../common/utils/dateRange';
import type { DoseRecord } from '../reminders/reminders.types';

export interface DailyAdherence {
  date: string;
  taken: number;
  totalDue: number;
  takenRate: number | null;
}

/**
 * Pure and deterministic, same pattern as `buildDailySummary` (activity module) and
 * `computeAdherenceSummary` (this module's single-range version): every day in [from, to]
 * gets a row, even an empty one, so a chart never has to guess at a gap. Never an LLM call.
 */
export function computeAdherenceTrend(doses: DoseRecord[], from: Date, to: Date): DailyAdherence[] {
  const byDay = new Map<string, { taken: number; skipped: number; missed: number }>();
  for (const dose of doses) {
    const key = dayKey(dose.scheduledFor);
    const bucket = byDay.get(key) ?? { taken: 0, skipped: 0, missed: 0 };
    if (dose.status === 'TAKEN') bucket.taken += 1;
    else if (dose.status === 'SKIPPED') bucket.skipped += 1;
    else if (dose.status === 'MISSED') bucket.missed += 1;
    byDay.set(key, bucket);
  }

  const days: DailyAdherence[] = [];
  // Walk local calendar days (APP_TIMEZONE) by key, so a 1 AM IST dose lands on its own day.
  const end = dayKey(to);
  for (let i = 0; ; i++) {
    const key = dayKey(addDays(from, i));
    if (key > end) break;
    const bucket = byDay.get(key) ?? { taken: 0, skipped: 0, missed: 0 };
    const totalDue = bucket.taken + bucket.skipped + bucket.missed;
    days.push({ date: key, taken: bucket.taken, totalDue, takenRate: totalDue > 0 ? Math.round((bucket.taken / totalDue) * 100) : null });
  }
  return days;
}
