import type { AuditLogger } from '../../common/audit/auditLog';
import { AppError } from '../../common/errors/AppError';
import type { MedicationMonitor, SafetyCheckResult } from '../medicationSafety/medicationSafety.types';
import type { DoseGenerator, DoseRepository } from '../reminders/reminders.types';
import type {
  CreateMedicineInput,
  MedicinePrescriptionRecord,
  MedicineRecord,
  MedicineScheduleRecord,
  MedicinesRepository,
  PrescriptionInput,
  UpdateMedicineInput,
  UpdateScheduleInput,
} from './medicines.types';

/** Used when no safety monitor is wired (e.g. narrow unit tests). */
const NO_MONITOR: MedicationMonitor = { onEvent: async () => null };

export class MedicinesService {
  constructor(
    private readonly repo: MedicinesRepository,
    private readonly doseGenerator: DoseGenerator,
    private readonly doseRepo: Pick<DoseRepository, 'deleteFuturePending'>,
    private readonly audit: AuditLogger,
    private readonly generationDaysAhead: number,
    /** Phase 13: deterministic safety re-check after every medication change. Never blocks the
     * change itself — the result is returned alongside it so the app can show any concern. */
    private readonly monitor: MedicationMonitor = NO_MONITOR,
  ) {}

  async createMedicine(elderId: string, input: Omit<CreateMedicineInput, 'elderId'>): Promise<{ medicine: MedicineRecord; safety: SafetyCheckResult | null }> {
    const medicine = await this.repo.createMedicine({ elderId, ...input });
    await this.audit.log({ actorId: elderId, action: 'MEDICINE_CREATED', targetType: 'Medicine', targetId: medicine.id });
    const safety = await this.monitor.onEvent(elderId, 'MEDICINE_ADDED');
    return { medicine, safety };
  }

  listMedicines(elderId: string, includeInactive: boolean): Promise<MedicineRecord[]> {
    return this.repo.listMedicinesForElder(elderId, includeInactive);
  }

  async getOwnedMedicine(elderId: string, id: string): Promise<MedicineRecord> {
    const medicine = await this.repo.findMedicineById(id);
    if (!medicine || medicine.elderId !== elderId) throw AppError.notFound('Medicine not found');
    return medicine;
  }

  async updateMedicine(elderId: string, id: string, input: UpdateMedicineInput): Promise<{ medicine: MedicineRecord; safety: SafetyCheckResult | null }> {
    await this.getOwnedMedicine(elderId, id);
    const updated = await this.repo.updateMedicine(id, input);
    await this.audit.log({ actorId: elderId, action: 'MEDICINE_UPDATED', targetType: 'Medicine', targetId: id });
    const safety = await this.monitor.onEvent(elderId, 'MEDICINE_UPDATED');
    return { medicine: updated, safety };
  }

  async deleteMedicine(elderId: string, id: string): Promise<MedicineRecord> {
    await this.getOwnedMedicine(elderId, id);
    const updated = await this.repo.deactivateMedicine(id);
    await this.audit.log({ actorId: elderId, action: 'MEDICINE_DELETED', targetType: 'Medicine', targetId: id });
    await this.monitor.onEvent(elderId, 'MEDICINE_REMOVED');
    return updated;
  }

  /** Records (or replaces) what the prescriber wrote, then re-checks against it. */
  async updatePrescription(
    elderId: string,
    medicineId: string,
    input: PrescriptionInput,
  ): Promise<{ prescription: MedicinePrescriptionRecord; safety: SafetyCheckResult | null }> {
    const medicine = await this.getOwnedMedicine(elderId, medicineId);
    if (!medicine.isActive) throw AppError.conflict('This medicine has been deleted');
    const prescription = await this.repo.upsertPrescription(medicineId, elderId, input);
    await this.audit.log({ actorId: elderId, action: 'PRESCRIPTION_UPDATED', targetType: 'Medicine', targetId: medicineId });
    const safety = await this.monitor.onEvent(elderId, 'PRESCRIPTION_CHANGED');
    return { prescription, safety };
  }

  async createSchedule(
    elderId: string,
    input: { medicineId: string; timesOfDay: string[]; daysOfWeek: number[]; startDate: Date; endDate?: Date | null },
  ): Promise<MedicineScheduleRecord> {
    const medicine = await this.getOwnedMedicine(elderId, input.medicineId);
    if (!medicine.isActive) throw AppError.conflict('This medicine has been deleted');

    const schedule = await this.repo.createSchedule({
      medicineId: medicine.id,
      elderId,
      timesOfDay: input.timesOfDay,
      daysOfWeek: input.daysOfWeek,
      startDate: input.startDate,
      endDate: input.endDate ?? null,
    });
    await this.doseGenerator.generateForSchedule(schedule, this.generationDaysAhead);
    await this.monitor.onEvent(elderId, 'SCHEDULE_CHANGED');
    return schedule;
  }

  listSchedules(elderId: string, medicineId?: string): Promise<MedicineScheduleRecord[]> {
    return this.repo.listSchedulesForElder(elderId, medicineId);
  }

  async getOwnedSchedule(elderId: string, id: string): Promise<MedicineScheduleRecord> {
    const schedule = await this.repo.findScheduleById(id);
    if (!schedule || schedule.elderId !== elderId) throw AppError.notFound('Schedule not found');
    return schedule;
  }

  async updateSchedule(elderId: string, id: string, input: UpdateScheduleInput): Promise<MedicineScheduleRecord> {
    await this.getOwnedSchedule(elderId, id);
    const updated = await this.repo.updateSchedule(id, input);

    // Not-yet-due doses no longer match the new schedule — drop and regenerate them.
    // Doses already reminded/taken/skipped/missed are history and are never touched.
    await this.doseRepo.deleteFuturePending(id, new Date());
    if (updated.isActive) await this.doseGenerator.generateForSchedule(updated, this.generationDaysAhead);
    await this.monitor.onEvent(elderId, 'SCHEDULE_CHANGED');
    return updated;
  }
}
