import { afterEach, describe, expect, it } from 'vitest';
import { addDays, dayKey, daysAgoRange, endOfDay, localWeekday, parseDayKey, startOfDay } from '../../src/common/utils/dateRange';

const savedTz = process.env.APP_TIMEZONE;
afterEach(() => {
  if (savedTz === undefined) delete process.env.APP_TIMEZONE;
  else process.env.APP_TIMEZONE = savedTz;
});

describe('dateRange in IST (Asia/Kolkata)', () => {
  const tz = 'Asia/Kolkata';

  it('"today" runs from IST midnight to IST midnight, not 5:30 AM to 5:29 AM', () => {
    const at1amIst = new Date('2026-11-30T19:30:00.000Z'); // Dec 1, 1:00 AM IST
    expect(dayKey(at1amIst, tz)).toBe('2026-12-01');
    expect(startOfDay(at1amIst, tz).toISOString()).toBe('2026-11-30T18:30:00.000Z');
    expect(endOfDay(at1amIst, tz).toISOString()).toBe('2026-12-01T18:29:59.999Z');
  });

  it('parses a calendar day as that IST day', () => {
    expect(parseDayKey('2026-12-01', tz).toISOString()).toBe('2026-11-30T18:30:00.000Z');
  });

  it('steps days and weekdays in IST, across month ends', () => {
    const lateNight = new Date('2026-11-30T17:00:00.000Z'); // Mon Nov 30, 10:30 PM IST
    expect(addDays(lateNight, 1, tz).toISOString()).toBe('2026-11-30T18:30:00.000Z'); // Dec 1 IST
    expect(localWeekday(lateNight, tz)).toBe(1);
    expect(localWeekday(new Date('2026-11-30T19:00:00.000Z'), tz)).toBe(2); // Tue 00:30 IST
  });

  it('daysAgoRange covers whole IST days, today included', () => {
    process.env.APP_TIMEZONE = tz;
    const { from, to } = daysAgoRange(7, new Date('2026-12-01T06:30:00.000Z'));
    expect(from.toISOString()).toBe('2026-11-24T18:30:00.000Z'); // Nov 25 IST
    expect(to.toISOString()).toBe('2026-12-01T18:29:59.999Z');
  });

  it('handles a DST zone too', () => {
    // New York switches to DST on 2026-03-08, so that local day is 23 hours long.
    const ny = 'America/New_York';
    const day = parseDayKey('2026-03-08', ny);
    expect(day.toISOString()).toBe('2026-03-08T05:00:00.000Z');
    expect(addDays(day, 1, ny).toISOString()).toBe('2026-03-09T04:00:00.000Z');
  });
});
