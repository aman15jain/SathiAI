import { logger } from '../../config/logger';
import { pushToUser } from '../push/pushDispatcher';
import type { DoseRepository } from './reminders.types';

/**
 * Pushes "time to take your medicine" to the elder the moment a dose becomes due. A dose is due
 * from its scheduled time until the missed-dose grace period ends; marking it REMINDED makes the
 * reminder fire once. Deterministic, no LLM. Run every minute by jobs/doseReminderInterval.ts.
 */
export class DoseReminderService {
  constructor(
    private readonly doses: DoseRepository,
    private readonly medicineName: (medicineId: string) => Promise<string | null>,
    private readonly graceMinutes: number,
  ) {}

  async sweep(now = new Date()): Promise<number> {
    const due = await this.doses.listOverdue(['SCHEDULED'], new Date(now.getTime() + 1));
    const windowStart = now.getTime() - this.graceMinutes * 60_000;
    let sent = 0;
    for (const dose of due) {
      // Already past the grace period: the missed-dose sweep owns it.
      if (dose.scheduledFor.getTime() <= windowStart) continue;
      await this.doses.updateStatus(dose.id, { status: 'REMINDED', remindedAt: now });
      const name = (await this.medicineName(dose.medicineId)) ?? 'your medicine';
      await pushToUser(dose.elderId, {
        title: 'Time for your medicine',
        body: `Please take ${name} now.`,
        data: { type: 'DOSE_DUE', doseId: dose.id, medicineId: dose.medicineId },
        urgent: true,
      });
      sent++;
    }
    return sent;
  }
}

export function startDoseReminderInterval(service: DoseReminderService, intervalSeconds: number): NodeJS.Timeout {
  const run = () => service.sweep().catch((err) => logger.error({ err }, 'dose reminder sweep failed'));
  void run();
  const timer = setInterval(run, intervalSeconds * 1000);
  timer.unref();
  return timer;
}
