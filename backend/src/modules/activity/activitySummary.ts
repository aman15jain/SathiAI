import { addDays, dayKey } from '../../common/utils/dateRange';

export interface DailyActivity {
  date: string;
  medicineInteractions: number;
  gameSessions: number;
  /** True if anything meaningful happened that day — the one signal the UI leads with. */
  active: boolean;
}

function countByDay(dates: Date[]): Map<string, number> {
  const counts = new Map<string, number>();
  for (const date of dates) {
    const key = dayKey(date);
    counts.set(key, (counts.get(key) ?? 0) + 1);
  }
  return counts;
}

/**
 * Pure and deterministic: every day in [from, to] gets a row, even ones with nothing in
 * them, so the UI can render a full week/month without gaps. No LLM involved — this is
 * arithmetic over timestamps already recorded for their own purposes (dose responses,
 * game sessions).
 */
export function buildDailySummary(from: Date, to: Date, medicineInteractionDates: Date[], gameSessionDates: Date[]): DailyActivity[] {
  const medicineCounts = countByDay(medicineInteractionDates);
  const gameCounts = countByDay(gameSessionDates);

  const days: DailyActivity[] = [];
  // Walk local calendar days (APP_TIMEZONE) by key, so a 1 AM IST dose lands on its own day.
  const end = dayKey(to);
  for (let i = 0; ; i++) {
    const key = dayKey(addDays(from, i));
    if (key > end) break;
    const medicineInteractions = medicineCounts.get(key) ?? 0;
    const gameSessions = gameCounts.get(key) ?? 0;
    days.push({ date: key, medicineInteractions, gameSessions, active: medicineInteractions > 0 || gameSessions > 0 });
  }
  return days;
}
