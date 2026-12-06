import { z } from 'zod';
import { CARE_SERVICE_TYPES } from '../careProviders/careProviders.validators';
import { BOOKING_HORIZON_DAYS } from './slots';

const uuid = z.string().uuid('Invalid id');
const dayKey = z.string().regex(/^\d{4}-\d{2}-\d{2}$/, 'Use a date like 2026-10-07');
/** A slot start on the half hour, 00:00 to 23:00. */
const startMinute = z.coerce
  .number()
  .int()
  .min(0)
  .max(23 * 60)
  .refine((m) => m % 30 === 0, 'Slots start on the hour or half hour');

/** Optional free text: '' and null both clear it. */
const optionalText = (max: number) =>
  z
    .union([z.string().trim().max(max), z.null()])
    .optional()
    .transform((v) => (v === '' ? null : v));

const phone = z
  .string()
  .trim()
  .max(30)
  .regex(/^[0-9+\-() .]+$/, 'Enter a valid phone number')
  .refine((v) => (v.match(/[0-9]/g) ?? []).length >= 6, 'Enter a valid phone number');

const idParam = z.object({ id: uuid });

export const searchSchema = z.object({
  query: z.object({
    q: z.string().trim().max(100).optional(),
    service: z.enum(CARE_SERVICE_TYPES).optional(),
    favorites: z.enum(['true', 'false']).optional(),
    limit: z.coerce.number().int().min(1).max(100).optional(),
  }),
});

export const professionalIdSchema = z.object({ params: idParam });

export const reviewsQuerySchema = z.object({
  params: idParam,
  query: z.object({ limit: z.coerce.number().int().min(1).max(50).optional(), before: z.string().datetime().optional() }),
});

export const slotsQuerySchema = z.object({
  params: idParam,
  query: z.object({ from: dayKey.optional(), days: z.coerce.number().int().min(1).max(BOOKING_HORIZON_DAYS).optional() }),
});

export const updateMyProfileSchema = z.object({
  body: z
    .object({
      fullName: z.string().trim().min(1, 'Name is required').max(120).optional(),
      phone: z.union([phone, z.literal(''), z.null()]).optional().transform((v) => (v === '' ? null : v)),
      headline: optionalText(80),
      about: optionalText(1500),
      primaryService: z.enum(CARE_SERVICE_TYPES).optional(),
      serviceTypes: z.array(z.enum(CARE_SERVICE_TYPES)).max(CARE_SERVICE_TYPES.length).optional().transform((v) => (v ? [...new Set(v)] : v)),
      skills: z.array(z.string().trim().min(1).max(40)).max(12).optional().transform((v) => (v ? [...new Set(v)] : v)),
      city: optionalText(80),
      /** Rupees per hour; stored in paise. */
      hourlyRate: z.union([z.number().int().min(50, 'The hourly rate must be at least Rs 50').max(20000), z.null()]).optional(),
      yearsExperience: z.union([z.number().int().min(0).max(60), z.null()]).optional(),
      isListed: z.boolean().optional(),
    })
    .strict()
    .transform(({ hourlyRate, ...v }) => {
      const out: Record<string, unknown> = Object.fromEntries(Object.entries(v).filter(([, value]) => value !== undefined));
      if (hourlyRate !== undefined) out.hourlyRatePaise = hourlyRate == null ? null : hourlyRate * 100;
      return out;
    })
    .refine((v) => Object.keys(v).length > 0, 'Provide at least one field to update'),
});

export const servicesSchema = z.object({
  body: z
    .object({
      services: z
        .array(z.object({ title: z.string().trim().min(1, 'Service name is required').max(60), description: optionalText(200).transform((v) => v ?? null) }).strict())
        .max(12),
    })
    .strict(),
});

export const availabilitySchema = z.object({
  body: z
    .object({ slots: z.array(z.object({ weekday: z.number().int().min(0).max(6), startMinute }).strict()).max(7 * 24) })
    .strict(),
});

export const verificationSchema = z.object({ params: idParam, body: z.object({ verified: z.boolean() }).strict() });

const address = z.string().trim().min(5, 'Enter the full visit address').max(300);

export const createBookingSchema = z.object({
  body: z
    .object({
      professionalId: uuid,
      elderId: uuid.optional(),
      serviceId: uuid.nullable().optional(),
      date: dayKey,
      startMinute,
      address,
      notes: optionalText(500),
    })
    .strict(),
});

export const listBookingsSchema = z.object({
  query: z.object({ elderId: uuid.optional(), scope: z.enum(['upcoming', 'past', 'all']).optional() }),
});

export const lastAddressSchema = z.object({ query: z.object({ elderId: uuid.optional() }) });

export const bookingIdSchema = z.object({ params: idParam });

export const updateBookingSchema = z.object({
  params: idParam,
  body: z
    .object({ address: address.optional(), notes: optionalText(500) })
    .strict()
    .transform((v) => Object.fromEntries(Object.entries(v).filter(([, value]) => value !== undefined)))
    .refine((v) => Object.keys(v).length > 0, 'Provide at least one field to update'),
});

export const rescheduleSchema = z.object({ params: idParam, body: z.object({ date: dayKey, startMinute }).strict() });

export const cancelSchema = z.object({ params: idParam, body: z.object({ reason: optionalText(300) }).strict().optional().default({}) });

export const reviewSchema = z.object({
  params: idParam,
  body: z.object({ rating: z.number().int().min(1, 'Choose 1 to 5 stars').max(5, 'Choose 1 to 5 stars'), comment: optionalText(1000) }).strict(),
});
