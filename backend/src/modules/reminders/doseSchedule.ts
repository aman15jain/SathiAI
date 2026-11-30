import { addDays, dayKey, localWeekday } from '../../common/utils/dateRange';
import type { CreateDoseInput, ScheduleForGeneration } from './reminders.types';

const DAY_MS = 86_400_000;

/**
 * Pure, deterministic: given a schedule and "now", returns the dose rows due to exist for the
 * next `daysAhead` days (today inclusive). No I/O, no randomness — easy to unit test and to
 * reason about independently of the database's insert-or-skip behaviour.
 *
 * Days are the elder's calendar days (APP_TIMEZONE): `startDate`, `endDate` and `daysOfWeek` all
 * mean local days. `timesOfDay` are UTC "HH:mm" — the app converts the time the elder picked to
 * UTC before saving — so each one is placed at the instant inside that local day where it falls
 * (e.g. 9:00 AM IST is stored as 03:30 and lands on the same IST day, and so does 1:00 AM IST,
 * stored as 19:30 of the previous UTC day).
 */
export function buildDoseInputs(schedule: ScheduleForGeneration, daysAhead: number, now: Date): CreateDoseInput[] {
  const inputs: CreateDoseInput[] = [];
  const startKey = dayKey(schedule.startDate);
  const endKey = schedule.endDate ? dayKey(schedule.endDate) : null;

  for (let offset = 0; offset <= daysAhead; offset++) {
    const dayStart = addDays(now, offset);
    const key = dayKey(dayStart);
    if (key < startKey) continue;
    if (endKey && key > endKey) continue;
    if (schedule.daysOfWeek.length > 0 && !schedule.daysOfWeek.includes(localWeekday(dayStart))) continue;
    const nextDayStart = addDays(now, offset + 1);

    for (const time of schedule.timesOfDay) {
      const [hours, minutes] = time.split(':').map(Number);
      // That UTC clock time on the UTC date the local day starts on, then shifted by whole days
      // until it sits inside [dayStart, nextDayStart).
      let at = Date.UTC(dayStart.getUTCFullYear(), dayStart.getUTCMonth(), dayStart.getUTCDate(), hours ?? 0, minutes ?? 0);
      while (at < dayStart.getTime()) at += DAY_MS;
      while (at >= nextDayStart.getTime()) at -= DAY_MS;
      inputs.push({ scheduleId: schedule.id, medicineId: schedule.medicineId, elderId: schedule.elderId, scheduledFor: new Date(at) });
    }
  }

  return inputs.sort((x, y) => x.scheduledFor.getTime() - y.scheduledFor.getTime());
}
