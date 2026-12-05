import type { Medicine, MedicineIngredient, MedicinePrescription, MedicineSchedule } from '@prisma/client';

export type MedicineIngredientRecord = MedicineIngredient;
export type MedicinePrescriptionRecord = MedicinePrescription;

/** A medicine with its recorded composition and prescription (Phase 13). Both are optional data:
 * an empty `ingredients` list / null `prescription` means "not recorded", never "none". */
export type MedicineRecord = Medicine & {
  ingredients: MedicineIngredientRecord[];
  prescription: MedicinePrescriptionRecord | null;
};
export type MedicineScheduleRecord = MedicineSchedule;

export interface IngredientInput {
  name: string;
  strengthAmount?: number | null;
  strengthUnit?: string | null;
}

export interface CreateMedicineInput {
  elderId: string;
  name: string;
  dosage: string;
  instructions?: string;
  genericName?: string | null;
  brandName?: string | null;
  doseUnit?: string | null;
  unitsPerDose?: number | null;
  ingredients?: IngredientInput[];
}

export interface UpdateMedicineInput {
  name?: string;
  dosage?: string;
  instructions?: string | null;
  genericName?: string | null;
  brandName?: string | null;
  doseUnit?: string | null;
  unitsPerDose?: number | null;
  /** When present, replaces the whole recorded composition. */
  ingredients?: IngredientInput[];
}

export interface PrescriptionInput {
  prescribedName?: string | null;
  prescribedStrengthAmount?: number | null;
  prescribedStrengthUnit?: string | null;
  unitsPerDose?: number | null;
  timesPerDay?: number | null;
  maxUnitsPerDay?: number | null;
  prescriberName?: string | null;
  prescribedOn?: Date | null;
  notes?: string | null;
}

export interface CreateScheduleInput {
  medicineId: string;
  elderId: string;
  timesOfDay: string[];
  daysOfWeek: number[];
  startDate: Date;
  endDate?: Date | null;
}

export interface UpdateScheduleInput {
  timesOfDay?: string[];
  daysOfWeek?: number[];
  endDate?: Date | null;
  isActive?: boolean;
}

export interface MedicinesRepository {
  createMedicine(input: CreateMedicineInput): Promise<MedicineRecord>;
  findMedicineById(id: string): Promise<MedicineRecord | null>;
  listMedicinesForElder(elderId: string, includeInactive: boolean): Promise<MedicineRecord[]>;
  updateMedicine(id: string, input: UpdateMedicineInput): Promise<MedicineRecord>;
  /** Soft delete: deactivates the medicine and all of its schedules in one transaction. */
  deactivateMedicine(id: string): Promise<MedicineRecord>;
  /** Creates or replaces the recorded prescription for a medicine. */
  upsertPrescription(medicineId: string, elderId: string, input: PrescriptionInput): Promise<MedicinePrescriptionRecord>;

  createSchedule(input: CreateScheduleInput): Promise<MedicineScheduleRecord>;
  findScheduleById(id: string): Promise<MedicineScheduleRecord | null>;
  listSchedulesForElder(elderId: string, medicineId?: string): Promise<MedicineScheduleRecord[]>;
  updateSchedule(id: string, input: UpdateScheduleInput): Promise<MedicineScheduleRecord>;
}
