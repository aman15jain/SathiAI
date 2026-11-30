import { describe, expect, it } from 'vitest';
import { classifyDoseTiming, isTakenLate } from '../../src/modules/adherence/doseWindow';

const T = new Date('2026-01-10T15:30:00.000Z'); // 9:00 PM IST
const at = (minutes: number) => new Date(T.getTime() + minutes * 60_000);

describe('classifyDoseTiming (60-minute missed threshold)', () => {
  it.each([
    [-6 * 60, 'TOO_EARLY'],
    [-16, 'TOO_EARLY'],
    [-15, 'ON_TIME'], // 8:45 PM
    [0, 'ON_TIME'],
    [15, 'ON_TIME'], // 9:15 PM
    [16, 'LATE'],
    [60, 'LATE'], // 10:00 PM
    [61, 'TOO_LATE'],
  ] as const)('%i minutes from the scheduled time -> %s', (offset, expected) => {
    expect(classifyDoseTiming(T, at(offset), 60)).toBe(expected);
  });
});

describe('isTakenLate', () => {
  it('is true only for a TAKEN dose confirmed after the on-time window', () => {
    expect(isTakenLate({ status: 'TAKEN', scheduledFor: T, respondedAt: at(30) })).toBe(true);
    expect(isTakenLate({ status: 'TAKEN', scheduledFor: T, respondedAt: at(10) })).toBe(false);
    expect(isTakenLate({ status: 'SKIPPED', scheduledFor: T, respondedAt: at(30) })).toBe(false);
    expect(isTakenLate({ status: 'SCHEDULED', scheduledFor: T, respondedAt: null })).toBe(false);
  });
});
