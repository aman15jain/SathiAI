import { z } from 'zod';
import { parseDayKey } from '../utils/dateRange';

/** Reusable `{ params: { [name]: uuid } }` validator for `/:id`-style routes. */
export function uuidParamSchema(name = 'id') {
  return z.object({ params: z.object({ [name]: z.string().uuid(`Invalid ${name}`) }) });
}

export const dateOnly = z
  .string()
  .regex(/^\d{4}-\d{2}-\d{2}$/, 'Expected a date in YYYY-MM-DD format')
  // A calendar day as the user means it: the start of that day in APP_TIMEZONE.
  .transform((s) => parseDayKey(s))
  .refine((d) => !Number.isNaN(d.getTime()), 'Invalid date');
