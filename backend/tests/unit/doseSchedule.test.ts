import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { buildDoseInputs } from '../../src/modules/reminders/doseSchedule';
import type { ScheduleForGeneration } from '../../src/modules/reminders/reminders.types';

// The app converts the time the elder picks to UTC "HH:mm" before saving, so in IST:
//   9:00 AM IST -> "03:30",  9:15 PM IST -> "15:45",  1:00 AM IST -> "19:30" (previous UTC day)
const savedTz = process.env.APP_TIMEZONE;
beforeEach(() => {
  process.env.APP_TIMEZONE = 'Asia/Kolkata';
});
afterEach(() => {
  if (savedTz === undefined) delete process.env.APP_TIMEZONE;
  else process.env.APP_TIMEZONE = savedTz;
});

const baseSchedule: ScheduleForGeneration = {
  id: 'schedule-1',
  medicineId: 'medicine-1',
  elderId: 'elder-1',
  timesOfDay: ['03:30', '15:45'], // 9:00 AM and 9:15 PM IST
  daysOfWeek: [],
  startDate: new Date('2025-12-31T18:30:00.000Z'), // Jan 1 (IST midnight, as the API parses "2026-01-01")
  endDate: null,
};

const now = new Date('2026-01-10T06:30:00.000Z'); // Saturday Jan 10, 12:00 PM IST
const iso = (inputs: { scheduledFor: Date }[]) => inputs.map((i) => i.scheduledFor.toISOString());

describe('buildDoseInputs (IST)', () => {
  it('generates one dose per time of day, for today through daysAhead, at the right instants', () => {
    expect(iso(buildDoseInputs(baseSchedule, 1, now))).toEqual([
      '2026-01-10T03:30:00.000Z', // Jan 10, 9:00 AM IST
      '2026-01-10T15:45:00.000Z', // Jan 10, 9:15 PM IST
      '2026-01-11T03:30:00.000Z',
      '2026-01-11T15:45:00.000Z',
    ]);
  });

  it('keeps an early-morning IST dose on its own IST day (the old UTC-day bug)', () => {
    const schedule = { ...baseSchedule, timesOfDay: ['19:30'] }; // 1:00 AM IST
    // Jan 10 and Jan 11 at 1:00 AM IST, which is 19:30 UTC on Jan 9 and Jan 10.
    expect(iso(buildDoseInputs(schedule, 1, now))).toEqual(['2026-01-09T19:30:00.000Z', '2026-01-10T19:30:00.000Z']);
  });

  it('never generates before startDate (an IST calendar day)', () => {
    const schedule = { ...baseSchedule, startDate: new Date('2026-01-10T18:30:00.000Z') }; // Jan 11 IST
    expect(iso(buildDoseInputs(schedule, 2, now))).toEqual([
      '2026-01-11T03:30:00.000Z',
      '2026-01-11T15:45:00.000Z',
      '2026-01-12T03:30:00.000Z',
      '2026-01-12T15:45:00.000Z',
    ]);
  });

  it('never generates after endDate (an IST calendar day)', () => {
    const schedule = { ...baseSchedule, endDate: new Date('2026-01-09T18:30:00.000Z') }; // Jan 10 IST
    expect(buildDoseInputs(schedule, 3, now)).toHaveLength(2); // only today, both times
  });

  it('also accepts schedules saved before this fix (dates stored as UTC midnight)', () => {
    const schedule = { ...baseSchedule, startDate: new Date('2026-01-11T00:00:00.000Z') }; // "2026-01-11"
    expect(iso(buildDoseInputs(schedule, 1, now))).toEqual(['2026-01-11T03:30:00.000Z', '2026-01-11T15:45:00.000Z']);
  });

  it('respects daysOfWeek using the IST weekday, even for a dose that is still the previous day in UTC', () => {
    // Only Sundays (0). Jan 11 2026 is a Sunday; its 1:00 AM IST dose is Saturday 19:30 in UTC.
    const schedule = { ...baseSchedule, timesOfDay: ['19:30'], daysOfWeek: [0] };
    expect(iso(buildDoseInputs(schedule, 6, now))).toEqual(['2026-01-10T19:30:00.000Z']);
  });

  it('is a pure function: identical inputs produce identical output', () => {
    expect(buildDoseInputs(baseSchedule, 2, now)).toEqual(buildDoseInputs(baseSchedule, 2, now));
  });
});
