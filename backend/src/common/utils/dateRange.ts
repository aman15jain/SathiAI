/**
 * Calendar-day logic in the app's timezone (APP_TIMEZONE, default Asia/Kolkata).
 *
 * Instants are still stored and compared in UTC — only the question "which *day* is this?"
 * depends on the timezone. Using UTC days made "today" run from 5:30 AM to 5:29 AM IST, so a
 * 1:00 AM dose showed up in the previous day's schedule. Every day boundary in the backend
 * goes through these helpers so they can't drift apart again.
 *
 * Implemented with Intl only (no dependency); handles DST zones too, though IST has none.
 */

export const DEFAULT_APP_TIMEZONE = 'Asia/Kolkata';

/** Read on every call (not cached) so tests can switch zones. Validated at startup in config/env.ts. */
export function appTimeZone(): string {
  return process.env.APP_TIMEZONE || DEFAULT_APP_TIMEZONE;
}

export function isValidTimeZone(tz: string): boolean {
  try {
    new Intl.DateTimeFormat('en-US', { timeZone: tz });
    return true;
  } catch {
    return false;
  }
}

interface LocalParts {
  year: number;
  month: number; // 1-12
  day: number;
  hour: number;
  minute: number;
  second: number;
}

const formatters = new Map<string, Intl.DateTimeFormat>();
function formatterFor(tz: string): Intl.DateTimeFormat {
  let f = formatters.get(tz);
  if (!f) {
    f = new Intl.DateTimeFormat('en-US', {
      timeZone: tz,
      hourCycle: 'h23',
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
      hour: '2-digit',
      minute: '2-digit',
      second: '2-digit',
    });
    formatters.set(tz, f);
  }
  return f;
}

function localParts(date: Date, tz = appTimeZone()): LocalParts {
  const parts = formatterFor(tz).formatToParts(date);
  const get = (type: Intl.DateTimeFormatPartTypes) => Number(parts.find((p) => p.type === type)!.value);
  return { year: get('year'), month: get('month'), day: get('day'), hour: get('hour'), minute: get('minute'), second: get('second') };
}

/** Milliseconds the zone is ahead of UTC at `date` (IST: +5:30). */
function offsetMs(date: Date, tz: string): number {
  const p = localParts(date, tz);
  const asIfUtc = Date.UTC(p.year, p.month - 1, p.day, p.hour, p.minute, p.second);
  return asIfUtc - Math.floor(date.getTime() / 1000) * 1000;
}

/** The instant local midnight starts on year-month-day (month 1-12; day may overflow, like Date.UTC). */
export function zonedMidnight(year: number, month: number, day: number, tz = appTimeZone()): Date {
  const guess = Date.UTC(year, month - 1, day);
  let result = guess - offsetMs(new Date(guess), tz);
  // Second pass corrects for an offset change (DST) between the guess and the answer.
  result = guess - offsetMs(new Date(result), tz);
  return new Date(result);
}

export function startOfDay(date: Date, tz = appTimeZone()): Date {
  const p = localParts(date, tz);
  return zonedMidnight(p.year, p.month, p.day, tz);
}

export function endOfDay(date: Date, tz = appTimeZone()): Date {
  const p = localParts(date, tz);
  return new Date(zonedMidnight(p.year, p.month, p.day + 1, tz).getTime() - 1);
}

/** Start of the local day `days` after the one containing `date` (negative goes back). */
export function addDays(date: Date, days: number, tz = appTimeZone()): Date {
  const p = localParts(date, tz);
  return zonedMidnight(p.year, p.month, p.day + days, tz);
}

/** "YYYY-MM-DD" of the local day containing `date`. */
export function dayKey(date: Date, tz = appTimeZone()): string {
  const p = localParts(date, tz);
  return `${p.year}-${String(p.month).padStart(2, '0')}-${String(p.day).padStart(2, '0')}`;
}

/** 0 = Sunday … 6 = Saturday, for the local day containing `date`. */
export function localWeekday(date: Date, tz = appTimeZone()): number {
  const p = localParts(date, tz);
  return new Date(Date.UTC(p.year, p.month - 1, p.day)).getUTCDay();
}

/** "YYYY-MM-DD" (a calendar day as the user means it) -> the instant that local day starts. */
export function parseDayKey(key: string, tz = appTimeZone()): Date {
  const [y, m, d] = key.split('-').map(Number);
  return zonedMidnight(y!, m!, d!, tz);
}

/** The `days`-day window ending today (inclusive), e.g. daysAgoRange(7) = last 7 days including today. */
export function daysAgoRange(days: number, now = new Date()): { from: Date; to: Date } {
  return { from: addDays(now, -(days - 1)), to: endOfDay(now) };
}
