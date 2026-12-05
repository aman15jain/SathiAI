import { z } from 'zod';
import { dateOnly } from '../../common/validators/idParam';
import { calendarDate } from '../medicationSafety/medicationSafety.validators';

// --- Phase 13: optional structured composition / prescription ---------------------------------

const optionalText = (max: number) => z.string().trim().min(1).max(max).nullable().optional();
const positiveAmount = z.number().positive().max(100_000);
const unit = z.string().trim().min(1).max(20);

const ingredientSchema = z
  .object({
    name: z.string().trim().min(1, 'Ingredient name is required').max(120),
    strengthAmount: positiveAmount.nullable().optional(),
    strengthUnit: unit.nullable().optional(),
  })
  .refine((i) => (i.strengthAmount == null) === (i.strengthUnit == null), 'Give both the strength amount and its unit, or neither');

const structuredFields = {
  genericName: optionalText(160),
  brandName: optionalText(160),
  doseUnit: optionalText(30),
  unitsPerDose: positiveAmount.max(100).nullable().optional(),
  ingredients: z.array(ingredientSchema).max(10).optional(),
};

export const createMedicineSchema = z.object({
  body: z.object({
    name: z.string().trim().min(1, 'Name is required').max(160),
    dosage: z.string().trim().min(1, 'Dosage is required').max(60),
    instructions: z.string().trim().max(500).optional(),
    ...structuredFields,
  }),
});

export const updateMedicineSchema = z.object({
  body: z
    .object({
      name: z.string().trim().min(1).max(160).optional(),
      dosage: z.string().trim().min(1).max(60).optional(),
      instructions: z.string().trim().max(500).nullable().optional(),
      ...structuredFields,
    })
    .refine((v) => Object.keys(v).length > 0, 'Provide at least one field to update'),
});

/** Everything optional: the prescription records what the prescriber actually wrote, and an
 * unknown value stays null (the safety engine then reports it as missing, never guesses). */
export const prescriptionSchema = z.object({
  body: z
    .object({
      prescribedName: optionalText(160),
      prescribedStrengthAmount: positiveAmount.nullable().optional(),
      prescribedStrengthUnit: unit.nullable().optional(),
      unitsPerDose: positiveAmount.max(100).nullable().optional(),
      timesPerDay: z.number().int().min(1).max(24).nullable().optional(),
      maxUnitsPerDay: positiveAmount.max(500).nullable().optional(),
      prescriberName: optionalText(160),
      prescribedOn: calendarDate.nullable().optional(),
      notes: z.string().trim().max(500).nullable().optional(),
    })
    .refine(
      (v) => (v.prescribedStrengthAmount == null) === (v.prescribedStrengthUnit == null),
      'Give both the prescribed strength and its unit, or neither',
    ),
});

export const listMedicinesQuerySchema = z.object({
  query: z.object({ includeInactive: z.enum(['true', 'false']).optional() }),
});

const timeOfDay = z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/, 'Expected 24-hour time as HH:mm');
const dayOfWeek = z.number().int().min(0).max(6);

export const createScheduleSchema = z
  .object({
    body: z.object({
      medicineId: z.string().uuid(),
      timesOfDay: z.array(timeOfDay).min(1, 'At least one time is required').max(6),
      daysOfWeek: z.array(dayOfWeek).max(7).default([]),
      startDate: dateOnly,
      endDate: dateOnly.optional(),
    }),
  })
  .refine((v) => !v.body.endDate || v.body.endDate >= v.body.startDate, {
    message: 'endDate must be on or after startDate',
    path: ['body', 'endDate'],
  });

export const updateScheduleSchema = z.object({
  body: z
    .object({
      timesOfDay: z.array(timeOfDay).min(1).max(6).optional(),
      daysOfWeek: z.array(dayOfWeek).max(7).optional(),
      endDate: dateOnly.nullable().optional(),
      isActive: z.boolean().optional(),
    })
    .refine((v) => Object.keys(v).length > 0, 'Provide at least one field to update'),
});

export const listSchedulesQuerySchema = z.object({
  query: z.object({ medicineId: z.string().uuid().optional() }),
});
