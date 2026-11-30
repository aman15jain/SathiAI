/**
 * When an elder is allowed to confirm a dose, relative to its scheduled time T:
 *
 *   before T-15m        TOO_EARLY  — can't be marked yet
 *   T-15m .. T+15m      ON_TIME    — marked taken
 *   T+15m .. T+missed   LATE       — still marked taken, but counts as "taken late"
 *   after  T+missed     TOO_LATE   — missed; nothing can be recorded any more
 *
 * `missedAfterMinutes` is the same grace period the missed-dose sweep uses
 * (MISSED_DOSE_GRACE_MINUTES, default 60), so the two can never disagree.
 *
 * Pure and deterministic — the Flutter app mirrors these exact numbers to enable/disable
 * its "Take Medicine" button (lib/features/medicines/domain/dose_window.dart).
 */
export const EARLY_WINDOW_MINUTES = 15;
export const ON_TIME_WINDOW_MINUTES = 15;

export type DoseTiming = 'TOO_EARLY' | 'ON_TIME' | 'LATE' | 'TOO_LATE';

const MINUTE = 60_000;

export function classifyDoseTiming(scheduledFor: Date, now: Date, missedAfterMinutes: number): DoseTiming {
  const diffMinutes = (now.getTime() - scheduledFor.getTime()) / MINUTE;
  if (diffMinutes < -EARLY_WINDOW_MINUTES) return 'TOO_EARLY';
  if (diffMinutes <= ON_TIME_WINDOW_MINUTES) return 'ON_TIME';
  if (diffMinutes <= missedAfterMinutes) return 'LATE';
  return 'TOO_LATE';
}

/** A TAKEN dose confirmed after the on-time window. Derived from timestamps, so no extra column is needed. */
export function isTakenLate(dose: { status: string; scheduledFor: Date; respondedAt: Date | null }): boolean {
  if (dose.status !== 'TAKEN' || !dose.respondedAt) return false;
  return dose.respondedAt.getTime() - dose.scheduledFor.getTime() > ON_TIME_WINDOW_MINUTES * MINUTE;
}
