import { z } from 'zod';

export const askSchema = z.object({
  body: z.object({
    query: z.string().trim().min(1, 'Please ask a question').max(500),
    language: z.string().trim().min(2).max(10).optional(),
    /** Required for a caregiver (the linked elder whose medicine it is); ignored for an elder. */
    elderId: z.string().uuid().optional(),
    /** The medicine whose page the question was asked on. */
    medicineName: z.string().trim().min(1).max(160).optional(),
  }),
});

export const caregiverInsightQuerySchema = z.object({
  query: z.object({
    elderId: z.string().uuid().optional(),
    language: z.string().trim().min(2).max(10).optional(),
  }),
});
