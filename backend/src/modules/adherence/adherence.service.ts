import type { AuditLogger } from '../../common/audit/auditLog';
import { AppError } from '../../common/errors/AppError';
import type { MedicationMonitor, SafetyCheckResult } from '../medicationSafety/medicationSafety.types';
import type { DoseRecord, DoseRepository } from '../reminders/reminders.types';
import { computeAdherenceSummary, type AdherenceSummary } from './adherence.summary';
import { computeAdherenceTrend, type DailyAdherence } from './adherence.trend';

import { classifyDoseTiming, EARLY_WINDOW_MINUTES } from './doseWindow';

// MISSED is deliberately not respondable: once the window has closed nothing can be recorded.
const RESPONDABLE_STATUSES = new Set(['SCHEDULED', 'REMINDED']);

export class AdherenceService {
  constructor(
    private readonly doseRepo: DoseRepository,
    private readonly audit: AuditLogger,
    /** Same value as the missed-dose sweep's grace period (MISSED_DOSE_GRACE_MINUTES). */
    private readonly missedAfterMinutes: number,
    private readonly now: () => Date = () => new Date(),
    /** Phase 13: re-checks cumulative confirmed doses after every response. Only an explicit
     * TAKEN confirmation counts as a dose taken — a reminder never does. */
    private readonly monitor: MedicationMonitor = { onEvent: async () => null },
  ) {}

  markTaken(elderId: string, doseId: string): Promise<{ dose: DoseRecord; safety: SafetyCheckResult | null }> {
    return this.respond(elderId, doseId, 'TAKEN');
  }

  markSkipped(elderId: string, doseId: string): Promise<{ dose: DoseRecord; safety: SafetyCheckResult | null }> {
    return this.respond(elderId, doseId, 'SKIPPED');
  }

  private async respond(elderId: string, doseId: string, status: 'TAKEN' | 'SKIPPED'): Promise<{ dose: DoseRecord; safety: SafetyCheckResult | null }> {
    const dose = await this.doseRepo.findById(doseId);
    if (!dose || dose.elderId !== elderId) throw AppError.notFound('Dose not found');
    if (!RESPONDABLE_STATUSES.has(dose.status)) {
      throw AppError.conflict(`This dose is already marked ${dose.status.toLowerCase()}`);
    }

    const now = this.now();
    const timing = classifyDoseTiming(dose.scheduledFor, now, this.missedAfterMinutes);
    if (timing === 'TOO_EARLY') {
      throw AppError.conflict(`It's too early for this dose. You can mark it from ${EARLY_WINDOW_MINUTES} minutes before its scheduled time.`);
    }
    if (timing === 'TOO_LATE') {
      throw AppError.conflict('This dose was missed. It can no longer be marked.');
    }

    const updated = await this.doseRepo.updateStatus(doseId, { status, respondedAt: now });
    await this.audit.log({
      actorId: elderId,
      action: status === 'TAKEN' ? 'DOSE_TAKEN' : 'DOSE_SKIPPED',
      targetType: 'MedicineDose',
      targetId: doseId,
    });
    const safety = await this.monitor.onEvent(elderId, status === 'TAKEN' ? 'DOSE_TAKEN' : 'DOSE_SKIPPED');
    return { dose: updated, safety };
  }

  async summary(elderId: string, from: Date, to: Date): Promise<AdherenceSummary> {
    const doses = await this.doseRepo.listForElderInRange(elderId, from, to);
    return computeAdherenceSummary(doses, from, to);
  }

  async trend(elderId: string, from: Date, to: Date): Promise<DailyAdherence[]> {
    const doses = await this.doseRepo.listForElderInRange(elderId, from, to);
    return computeAdherenceTrend(doses, from, to);
  }
}
