import { describe, expect, it } from 'vitest';
import type { SafetyCheckTrigger } from '../../src/modules/medicationSafety/medicationSafety.types';
import { NotificationsService } from '../../src/modules/notifications/notifications.service';
import { MissedDoseService } from '../../src/modules/reminders/missedDose.service';
import { InMemoryNotificationsRepository } from '../fakes/inMemoryNotifications';
import { InMemoryDoseRepository } from '../fakes/inMemoryReminders';
import { RecordingAuditLogger } from '../fakes/recordingAuditLogger';

describe('continuous monitoring hooks', () => {
  it('the missed-dose sweep re-checks each affected elder once, after marking doses MISSED', async () => {
    const doses = new InMemoryDoseRepository();
    const at = new Date('2026-01-01T08:00:00.000Z');
    await doses.createManySkipDuplicates([
      { scheduleId: 's1', medicineId: 'm1', elderId: 'elder-a', scheduledFor: at },
      { scheduleId: 's2', medicineId: 'm2', elderId: 'elder-a', scheduledFor: at },
      { scheduleId: 's3', medicineId: 'm3', elderId: 'elder-b', scheduledFor: at },
    ]);
    const calls: { elderId: string; trigger: SafetyCheckTrigger; missedSoFar: number }[] = [];
    const monitor = {
      onEvent: async (elderId: string, trigger: SafetyCheckTrigger) => {
        calls.push({ elderId, trigger, missedSoFar: [...doses.doses.values()].filter((d) => d.status === 'MISSED').length });
        return null;
      },
    };
    const service = new MissedDoseService(
      doses,
      { listAcceptedCaregiverIds: async () => [] },
      { getNotificationPreferences: async () => ({ notifyOnMissedDose: true }) },
      new NotificationsService(new InMemoryNotificationsRepository()),
      new RecordingAuditLogger(),
      60,
      monitor,
    );

    await service.sweep(new Date(at.getTime() + 2 * 60 * 60_000));
    expect(calls.map((c) => [c.elderId, c.trigger])).toEqual([
      ['elder-a', 'DOSE_MISSED'],
      ['elder-b', 'DOSE_MISSED'],
    ]);
    expect(calls.every((c) => c.missedSoFar === 3)).toBe(true);
  });

  it('a sweep with nothing overdue triggers no checks', async () => {
    let called = false;
    const service = new MissedDoseService(
      new InMemoryDoseRepository(),
      { listAcceptedCaregiverIds: async () => [] },
      { getNotificationPreferences: async () => ({ notifyOnMissedDose: true }) },
      new NotificationsService(new InMemoryNotificationsRepository()),
      new RecordingAuditLogger(),
      60,
      { onEvent: async () => ((called = true), null) },
    );
    await service.sweep();
    expect(called).toBe(false);
  });
});
