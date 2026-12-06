import { addDays, dayKey, localWeekday, parseDayKey } from '../../common/utils/dateRange';
import type { WeeklySlot } from './findCaregivers.types';

/** Every booking is one hour: the slot length the availability editor and the price use. */
export const SLOT_MINUTES = 60;
/** A visit can't be booked for the next hour: the professional needs time to get there. */
export const MIN_LEAD_MINUTES = 60;
/** How far ahead families can book. */
export const BOOKING_HORIZON_DAYS = 30;

export interface DaySlots {
  /** "YYYY-MM-DD" in APP_TIMEZONE. */
  date: string;
  weekday: number;
  slots: { startMinute: number; startAt: string; available: boolean }[];
}

/** The instant a slot starts: local midnight of `date` plus `startMinute`. */
export function slotStart(date: string, startMinute: number): Date {
  return new Date(parseDayKey(date).getTime() + startMinute * 60_000);
}

export function isWeeklySlot(availability: WeeklySlot[], date: string, startMinute: number): boolean {
  const weekday = localWeekday(parseDayKey(date));
  return availability.some((s) => s.weekday === weekday && s.startMinute === startMinute);
}

/** Why a requested start can't be booked (ignoring other bookings), or null when it can. */
export function slotProblem(availability: WeeklySlot[], date: string, startMinute: number, now: Date): string | null {
  if (!isWeeklySlot(availability, date, startMinute)) return "That time is not one of this caregiver's available slots";
  const start = slotStart(date, startMinute).getTime();
  if (start < now.getTime() + MIN_LEAD_MINUTES * 60_000) return 'Please choose a time at least an hour from now';
  if (start > addDays(now, BOOKING_HORIZON_DAYS).getTime()) return `Bookings can be made up to ${BOOKING_HORIZON_DAYS} days ahead`;
  return null;
}

/**
 * The concrete slots for `days` local days starting at `fromDate` (default today), each marked
 * available unless it is too soon, beyond the horizon, or already booked. Days without any weekly
 * slot are still returned (empty), so the date strip always shows a full week.
 */
export function buildDaySlots(availability: WeeklySlot[], taken: Date[], now: Date, days: number, fromDate?: string): DaySlots[] {
  const takenSet = new Set(taken.map((d) => d.getTime()));
  const first = fromDate ? parseDayKey(fromDate) : addDays(now, 0);
  const out: DaySlots[] = [];
  for (let i = 0; i < days; i++) {
    const day = addDays(first, i);
    const date = dayKey(day);
    const weekday = localWeekday(day);
    const slots = availability
      .filter((s) => s.weekday === weekday)
      .sort((a, b) => a.startMinute - b.startMinute)
      .map((s) => {
        const start = slotStart(date, s.startMinute);
        const available = slotProblem(availability, date, s.startMinute, now) === null && !takenSet.has(start.getTime());
        return { startMinute: s.startMinute, startAt: start.toISOString(), available };
      });
    out.push({ date, weekday, slots });
  }
  return out;
}
