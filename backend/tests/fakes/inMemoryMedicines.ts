import { randomUUID } from 'node:crypto';
import { normalizeSubstance } from '../../src/modules/medicationSafety/normalize';
import type {
  CreateMedicineInput,
  CreateScheduleInput,
  IngredientInput,
  MedicineIngredientRecord,
  MedicinePrescriptionRecord,
  MedicineRecord,
  MedicinesRepository,
  MedicineScheduleRecord,
  PrescriptionInput,
  UpdateMedicineInput,
  UpdateScheduleInput,
} from '../../src/modules/medicines/medicines.types';

function toIngredients(medicineId: string, inputs: IngredientInput[]): MedicineIngredientRecord[] {
  return inputs.map((i) => ({
    id: randomUUID(),
    medicineId,
    name: i.name,
    normalizedName: normalizeSubstance(i.name),
    strengthAmount: i.strengthAmount ?? null,
    strengthUnit: i.strengthUnit ?? null,
    createdAt: new Date(),
  }));
}

export class InMemoryMedicinesRepository implements MedicinesRepository {
  readonly medicines = new Map<string, MedicineRecord>();
  readonly schedules = new Map<string, MedicineScheduleRecord>();

  async createMedicine(input: CreateMedicineInput): Promise<MedicineRecord> {
    const now = new Date();
    const id = randomUUID();
    const medicine: MedicineRecord = {
      id,
      elderId: input.elderId,
      name: input.name,
      dosage: input.dosage,
      instructions: input.instructions ?? null,
      genericName: input.genericName ?? null,
      brandName: input.brandName ?? null,
      doseUnit: input.doseUnit ?? null,
      unitsPerDose: input.unitsPerDose ?? null,
      isActive: true,
      createdAt: now,
      updatedAt: now,
      ingredients: toIngredients(id, input.ingredients ?? []),
      prescription: null,
    };
    this.medicines.set(medicine.id, medicine);
    return medicine;
  }

  async findMedicineById(id: string): Promise<MedicineRecord | null> {
    return this.medicines.get(id) ?? null;
  }

  async listMedicinesForElder(elderId: string, includeInactive: boolean): Promise<MedicineRecord[]> {
    return [...this.medicines.values()]
      .filter((m) => m.elderId === elderId && (includeInactive || m.isActive))
      .sort((a, b) => b.createdAt.getTime() - a.createdAt.getTime());
  }

  async updateMedicine(id: string, input: UpdateMedicineInput): Promise<MedicineRecord> {
    const medicine = this.medicines.get(id);
    if (!medicine) throw new Error('medicine not found');
    const { ingredients, ...fields } = input;
    Object.assign(medicine, fields, { updatedAt: new Date() });
    if (ingredients) medicine.ingredients = toIngredients(id, ingredients);
    return medicine;
  }

  async deactivateMedicine(id: string): Promise<MedicineRecord> {
    const medicine = this.medicines.get(id);
    if (!medicine) throw new Error('medicine not found');
    medicine.isActive = false;
    medicine.updatedAt = new Date();
    for (const schedule of this.schedules.values()) {
      if (schedule.medicineId === id) {
        schedule.isActive = false;
        schedule.updatedAt = new Date();
      }
    }
    return medicine;
  }

  async upsertPrescription(medicineId: string, elderId: string, input: PrescriptionInput): Promise<MedicinePrescriptionRecord> {
    const medicine = this.medicines.get(medicineId);
    if (!medicine) throw new Error('medicine not found');
    const now = new Date();
    const base: MedicinePrescriptionRecord = medicine.prescription ?? {
      id: randomUUID(),
      medicineId,
      elderId,
      prescribedName: null,
      prescribedStrengthAmount: null,
      prescribedStrengthUnit: null,
      unitsPerDose: null,
      timesPerDay: null,
      maxUnitsPerDay: null,
      prescriberName: null,
      prescribedOn: null,
      notes: null,
      createdAt: now,
      updatedAt: now,
    };
    const defined = Object.fromEntries(Object.entries(input).filter(([, v]) => v !== undefined));
    medicine.prescription = { ...base, ...defined, updatedAt: now };
    return medicine.prescription;
  }

  async createSchedule(input: CreateScheduleInput): Promise<MedicineScheduleRecord> {
    const now = new Date();
    const schedule: MedicineScheduleRecord = {
      id: randomUUID(),
      medicineId: input.medicineId,
      elderId: input.elderId,
      timesOfDay: input.timesOfDay,
      daysOfWeek: input.daysOfWeek,
      startDate: input.startDate,
      endDate: input.endDate ?? null,
      isActive: true,
      createdAt: now,
      updatedAt: now,
    };
    this.schedules.set(schedule.id, schedule);
    return schedule;
  }

  async findScheduleById(id: string): Promise<MedicineScheduleRecord | null> {
    return this.schedules.get(id) ?? null;
  }

  async listSchedulesForElder(elderId: string, medicineId?: string): Promise<MedicineScheduleRecord[]> {
    return [...this.schedules.values()]
      .filter((s) => s.elderId === elderId && (!medicineId || s.medicineId === medicineId))
      .sort((a, b) => b.createdAt.getTime() - a.createdAt.getTime());
  }

  async updateSchedule(id: string, input: UpdateScheduleInput): Promise<MedicineScheduleRecord> {
    const schedule = this.schedules.get(id);
    if (!schedule) throw new Error('schedule not found');
    Object.assign(schedule, input, { updatedAt: new Date() });
    return schedule;
  }
}
