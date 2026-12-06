import { z } from 'zod';

const elderId = z.string().uuid().optional();

/**
 * A calendar date that is NOT an instant (date of birth, prescription date): stored as a
 * Postgres DATE, so it's parsed as UTC midnight to keep the same Y-M-D on the way back out.
 * (Day *boundaries* for monitoring use APP_TIMEZONE via common/utils/dateRange.ts.)
 */
export const calendarDate = z
  .string()
  .regex(/^\d{4}-\d{2}-\d{2}$/, 'Expected a date in YYYY-MM-DD format')
  .transform((s) => {
    const [y, m, d] = s.split('-').map(Number);
    return new Date(Date.UTC(y!, m! - 1, d!));
  })
  .refine((d) => !Number.isNaN(d.getTime()), 'Invalid date');

export const elderScopeQuerySchema = z.object({ query: z.object({ elderId }) });

export const concernsQuerySchema = z.object({
  query: z.object({ elderId, includeResolved: z.enum(['true', 'false']).optional() }),
});

export const timelineQuerySchema = z.object({
  query: z
    .object({
      elderId,
      from: z.string().regex(/^\d{4}-\d{2}-\d{2}$/).optional(),
      to: z.string().regex(/^\d{4}-\d{2}-\d{2}$/).optional(),
    })
    .refine((q) => (q.from === undefined) === (q.to === undefined), 'Provide both from and to, or neither'),
});

export const resolveConcernSchema = z.object({
  body: z.object({ note: z.string().trim().max(500).optional() }).default({}),
});

export const sideEffectReportSchema = z.object({
  body: z.object({
    description: z.string().trim().min(2, 'Please describe how you feel').max(1000),
    channel: z.enum(['VOICE', 'TEXT']).default('TEXT'),
    /** Language of the elder's reply: English, Hindi (Devanagari) or Hinglish. */
    language: z.enum(['en', 'hi', 'hinglish']).optional(),
  }),
});

const organFunction = z.enum(['UNKNOWN', 'NORMAL', 'IMPAIRED']);

export const healthProfileSchema = z.object({
  body: z
    .object({
      dateOfBirth: calendarDate
        .refine((d) => d.getTime() < Date.now(), 'Date of birth must be in the past')
        .nullable()
        .optional(),
      kidneyFunction: organFunction.optional(),
      liverFunction: organFunction.optional(),
      noKnownAllergies: z.boolean().optional(),
    })
    .refine((v) => Object.keys(v).length > 0, 'Provide at least one field to update'),
});

export const addAllergySchema = z.object({
  body: z.object({
    substance: z.string().trim().min(2, 'Please enter what the allergy is to').max(120),
    reaction: z.string().trim().max(200).optional(),
  }),
});
