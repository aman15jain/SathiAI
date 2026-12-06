import { z } from 'zod';
import { TRACKER_KINDS } from './healthTracker.service';

const elderId = z.string().uuid().optional();
const instant = z.coerce.date().refine((d) => !Number.isNaN(d.getTime()), 'Invalid time');
const reading = z.number().finite();
const note = z.string().trim().max(200).nullable().optional();
const entryId = z.string().min(1).max(80);

export const overviewQuerySchema = z.object({
  query: z.object({ elderId, days: z.coerce.number().int().refine((d) => d === 7 || d === 30, 'days must be 7 or 30').default(7) }),
});

export const logsQuerySchema = z.object({
  query: z.object({ elderId, limit: z.coerce.number().int().min(1).max(100).default(20), before: instant.optional() }),
});

/** Ranges and the systolic/diastolic pair are checked by the service, with friendly messages. */
export const addEntrySchema = z.object({
  query: z.object({ elderId }),
  body: z.object({
    kind: z.enum(TRACKER_KINDS),
    value: reading.optional(),
    systolic: reading.optional(),
    diastolic: reading.optional(),
    measuredAt: instant,
    note,
  }),
});

export const updateEntrySchema = z.object({
  params: z.object({ id: entryId }),
  query: z.object({ elderId }),
  body: z
    .object({ value: reading.optional(), systolic: reading.optional(), diastolic: reading.optional(), measuredAt: instant.optional(), note })
    .refine((b) => Object.values(b).some((x) => x !== undefined), 'Nothing to change'),
});

export const deleteEntrySchema = z.object({ params: z.object({ id: entryId }), query: z.object({ elderId }) });
