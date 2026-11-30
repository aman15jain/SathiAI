import { AppError } from '../../common/errors/AppError';
import type { DoseRecord, DoseRepository } from './reminders.types';
import { endOfDay, startOfDay } from '../../common/utils/dateRange';

export class RemindersService {
  constructor(private readonly repo: DoseRepository) {}

  /** No `from`/`to` given -> today, in APP_TIMEZONE. `to` includes that whole day. */
  listDoses(elderId: string, from?: Date, to?: Date): Promise<DoseRecord[]> {
    const now = new Date();
    return this.repo.listForElderInRange(elderId, from ?? startOfDay(now), to ? endOfDay(to) : endOfDay(now));
  }

  async markReminded(elderId: string, doseId: string): Promise<DoseRecord> {
    const dose = await this.repo.findById(doseId);
    if (!dose || dose.elderId !== elderId) throw AppError.notFound('Dose not found');
    if (dose.status !== 'SCHEDULED') throw AppError.conflict(`This dose is already ${dose.status.toLowerCase()}`);
    return this.repo.updateStatus(doseId, { status: 'REMINDED', remindedAt: new Date() });
  }
}
