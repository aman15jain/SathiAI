import type { PrismaClient } from '@prisma/client';
import { normalizeSubstance } from '../medicationSafety/normalize';
import type {
  CreateMedicineInput,
  CreateScheduleInput,
  IngredientInput,
  MedicinePrescriptionRecord,
  MedicineRecord,
  MedicineScheduleRecord,
  MedicinesRepository,
  PrescriptionInput,
  UpdateMedicineInput,
  UpdateScheduleInput,
} from './medicines.types';

const withDetails = { ingredients: { orderBy: { createdAt: 'asc' as const } }, prescription: true } as const;

function ingredientRows(ingredients: IngredientInput[]) {
  return ingredients.map((i) => ({
    name: i.name,
    normalizedName: normalizeSubstance(i.name),
    strengthAmount: i.strengthAmount ?? null,
    strengthUnit: i.strengthUnit ?? null,
  }));
}

export class PrismaMedicinesRepository implements MedicinesRepository {
  constructor(private readonly prisma: PrismaClient) {}

  createMedicine(input: CreateMedicineInput): Promise<MedicineRecord> {
    const { ingredients, ...medicine } = input;
    return this.prisma.medicine.create({
      data: { ...medicine, ...(ingredients?.length ? { ingredients: { create: ingredientRows(ingredients) } } : {}) },
      include: withDetails,
    });
  }

  findMedicineById(id: string): Promise<MedicineRecord | null> {
    return this.prisma.medicine.findUnique({ where: { id }, include: withDetails });
  }

  listMedicinesForElder(elderId: string, includeInactive: boolean): Promise<MedicineRecord[]> {
    return this.prisma.medicine.findMany({
      where: { elderId, ...(includeInactive ? {} : { isActive: true }) },
      orderBy: { createdAt: 'desc' },
      include: withDetails,
    });
  }

  updateMedicine(id: string, input: UpdateMedicineInput): Promise<MedicineRecord> {
    const { ingredients, ...fields } = input;
    return this.prisma.$transaction(async (tx) => {
      if (ingredients) {
        await tx.medicineIngredient.deleteMany({ where: { medicineId: id } });
        if (ingredients.length) {
          await tx.medicineIngredient.createMany({ data: ingredientRows(ingredients).map((row) => ({ ...row, medicineId: id })) });
        }
      }
      return tx.medicine.update({ where: { id }, data: fields, include: withDetails });
    });
  }

  deactivateMedicine(id: string): Promise<MedicineRecord> {
    return this.prisma.$transaction(async (tx) => {
      await tx.medicineSchedule.updateMany({ where: { medicineId: id }, data: { isActive: false } });
      // Doses nobody has answered yet would otherwise linger on today's schedule and later be
      // flagged as missed. Taken/skipped/missed history is kept.
      await tx.medicineDose.deleteMany({ where: { medicineId: id, status: { in: ['SCHEDULED', 'REMINDED'] } } });
      return tx.medicine.update({ where: { id }, data: { isActive: false }, include: withDetails });
    });
  }

  upsertPrescription(medicineId: string, elderId: string, input: PrescriptionInput): Promise<MedicinePrescriptionRecord> {
    return this.prisma.medicinePrescription.upsert({
      where: { medicineId },
      create: { ...input, medicineId, elderId },
      update: input,
    });
  }

  createSchedule(input: CreateScheduleInput): Promise<MedicineScheduleRecord> {
    return this.prisma.medicineSchedule.create({ data: input });
  }

  findScheduleById(id: string): Promise<MedicineScheduleRecord | null> {
    return this.prisma.medicineSchedule.findUnique({ where: { id } });
  }

  listSchedulesForElder(elderId: string, medicineId?: string): Promise<MedicineScheduleRecord[]> {
    return this.prisma.medicineSchedule.findMany({
      where: { elderId, ...(medicineId ? { medicineId } : {}) },
      orderBy: { createdAt: 'desc' },
    });
  }

  updateSchedule(id: string, input: UpdateScheduleInput): Promise<MedicineScheduleRecord> {
    return this.prisma.medicineSchedule.update({ where: { id }, data: input });
  }
}
