import { z } from 'zod';
import { HEALTH_METRIC_TYPES } from './healthMetrics';

const elderId = z.string().uuid().optional();
const realPlatform = z.enum(['HEALTH_CONNECT', 'APPLE_HEALTH']);
const metric = z.enum(HEALTH_METRIC_TYPES as [string, ...string[]]);
const instant = z.coerce.date().refine((d) => !Number.isNaN(d.getTime()), 'Invalid timestamp');

export const scopeQuerySchema = z.object({ query: z.object({ elderId }) });

export const summaryQuerySchema = z.object({
  query: z.object({ elderId, days: z.coerce.number().int().refine((d) => [1, 7, 30, 90].includes(d), 'days must be 1, 7, 30 or 90').default(7) }),
});

export const historyQuerySchema = z.object({
  params: z.object({ metric }),
  query: z.object({ elderId, days: z.coerce.number().int().refine((d) => [1, 7, 30, 90].includes(d), 'days must be 1, 7, 30 or 90').default(7) }),
});

export const sharingSchema = z.object({ body: z.object({ shareWithCaregivers: z.boolean() }) });

export const connectSchema = z.object({
  body: z.object({
    platform: realPlatform,
    grantedMetrics: z.array(metric).max(HEALTH_METRIC_TYPES.length),
    // Explicit consent is required: the app must have asked the elder first.
    consent: z.literal(true, { errorMap: () => ({ message: 'Health data can only be read with your consent' }) }),
  }),
});

export const disconnectSchema = z.object({ body: z.object({ platform: z.enum(['HEALTH_CONNECT', 'APPLE_HEALTH', 'DEMO']) }) });

export const syncSchema = z.object({
  body: z.object({
    platform: realPlatform,
    records: z
      .array(
        z.object({
          metricType: z.string().min(1).max(40),
          value: z.number(),
          unit: z.string().min(1).max(20),
          startTime: instant,
          endTime: instant,
          sourceName: z.string().max(120).nullable().optional(),
          sourceDevice: z.string().max(120).nullable().optional(),
          externalId: z.string().max(200).nullable().optional(),
          aggregate: z.boolean().optional(),
          metadata: z.record(z.unknown()).nullable().optional(),
        }),
      )
      .max(5000, 'Send at most 5000 records per request'),
  }),
});

export const syncFailureSchema = z.object({ body: z.object({ platform: realPlatform, error: z.string().trim().min(1).max(300) }) });

export const demoReloadSchema = z.object({ body: z.object({ reset: z.boolean().default(false) }).default({}) });
