import { z } from 'zod';

export const CARE_SERVICE_TYPES = ['NURSING', 'ELDER_CARE', 'PHYSIOTHERAPY', 'COMPANION', 'OTHER'] as const;

const phone = z
  .string()
  .trim()
  .min(1, 'Phone number is required')
  .max(30)
  .regex(/^[0-9+\-() .]+$/, 'Enter a valid phone number')
  .refine((v) => (v.match(/[0-9]/g) ?? []).length >= 6, 'Enter a valid phone number');

/** Optional free text: '' and null both clear it. */
const optionalText = (max: number) =>
  z
    .union([z.string().trim().max(max), z.null()])
    .optional()
    .transform((v) => (v === '' ? null : v));

const fields = {
  serviceType: z.enum(CARE_SERVICE_TYPES),
  name: z.string().trim().min(1, 'Name is required').max(120),
  phone,
  organization: optionalText(120),
  visitSchedule: optionalText(120),
  notes: optionalText(500),
};

export const createCareProviderSchema = z.object({
  body: z.object({ elderId: z.string().uuid('Invalid elderId'), ...fields }).strict(),
});

export const updateCareProviderSchema = z.object({
  body: z
    .object({
      serviceType: fields.serviceType.optional(),
      name: fields.name.optional(),
      phone: phone.optional(),
      organization: fields.organization,
      visitSchedule: fields.visitSchedule,
      notes: fields.notes,
    })
    .strict()
    .transform((v) => Object.fromEntries(Object.entries(v).filter(([, value]) => value !== undefined)))
    .refine((v) => Object.keys(v).length > 0, 'Provide at least one field to update'),
});

export const listCareProvidersQuerySchema = z.object({ query: z.object({ elderId: z.string().uuid().optional() }) });
