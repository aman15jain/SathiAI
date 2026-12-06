import { z } from 'zod';
import { MAX_MESSAGE_LENGTH } from './communication.types';

const userIdParam = z.object({ userId: z.string().uuid() });

export const listMessagesSchema = z.object({
  params: userIdParam,
  query: z.object({
    before: z.string().datetime().optional(),
    limit: z.coerce.number().int().min(1).max(100).optional(),
  }),
});

export const sendMessageSchema = z.object({
  body: z
    .object({
      recipientId: z.string().uuid(),
      body: z.string().trim().min(1, 'Message cannot be empty').max(MAX_MESSAGE_LENGTH),
    })
    .strict(),
});

export const markReadSchema = z.object({ params: userIdParam });

export const callHistorySchema = z.object({
  query: z.object({ limit: z.coerce.number().int().min(1).max(100).optional() }),
});

// --- Socket.IO event payloads (validated the same strict way) ---

export const socketCallStart = z.object({ calleeId: z.string().uuid(), media: z.enum(['AUDIO', 'VIDEO']) }).strict();
export const socketCallId = z.object({ callId: z.string().uuid() }).strict();
export const socketCallEnd = z
  .object({ callId: z.string().uuid(), failed: z.boolean().optional(), reason: z.string().max(60).optional() })
  .strict();
export const socketSignal = z
  .object({
    callId: z.string().uuid(),
    kind: z.enum(['offer', 'answer', 'ice', 'renegotiate']),
    payload: z.unknown(),
  })
  .strict()
  // An SDP is a few KB; anything far larger is not a legitimate signal.
  .refine((v) => JSON.stringify(v.payload ?? null).length <= 64_000, { message: 'Signal too large' });
export const socketMessageSend = z.object({ recipientId: z.string().uuid(), body: z.string().trim().min(1).max(MAX_MESSAGE_LENGTH) }).strict();
export const socketMessageRead = z.object({ userId: z.string().uuid() }).strict();
