import { z } from 'zod';
import { SUPPORTED_LANGUAGES } from './users.types';

export const notificationPreferencesSchema = z.object({
  body: z.object({
    notifyOnMissedDose: z.boolean(),
  }),
});

const phone = z
  .string()
  .trim()
  .max(30)
  .regex(/^[0-9+\-() .]+$/, 'Enter a valid phone number')
  .refine((v) => (v.match(/[0-9]/g) ?? []).length >= 6, 'Enter a valid phone number');

export const updateProfileSchema = z.object({
  body: z
    .object({
      fullName: z.string().trim().min(1, 'Name is required').max(120).optional(),
      // An empty string clears the number, same as null.
      phone: z.union([phone, z.literal('').transform(() => null), z.null()]).optional(),
      preferredLanguage: z.enum(SUPPORTED_LANGUAGES).optional(),
    })
    .strict()
    .refine((v) => Object.keys(v).length > 0, 'Provide at least one field to update'),
});
