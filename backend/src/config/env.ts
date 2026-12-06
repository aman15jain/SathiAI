import 'dotenv/config';
import { z } from 'zod';
import { DEFAULT_APP_TIMEZONE, isValidTimeZone } from '../common/utils/dateRange';

const schema = z.object({
  NODE_ENV: z.enum(['development', 'test', 'production']).default('development'),
  PORT: z.coerce.number().int().positive().default(4000),
  LOG_LEVEL: z.enum(['fatal', 'error', 'warn', 'info', 'debug', 'trace', 'silent']).default('info'),
  CORS_ORIGINS: z.string().default(''),
  DATABASE_URL: z.string().min(1),
  JWT_SECRET: z.string().min(16, 'JWT_SECRET must be at least 16 characters'),
  // Doubles as the pepper mixed into hashed refresh tokens (see common/utils/tokens.ts).
  JWT_REFRESH_SECRET: z.string().min(16, 'JWT_REFRESH_SECRET must be at least 16 characters'),
  ACCESS_TOKEN_TTL_SECONDS: z.coerce.number().int().positive().default(900),
  REFRESH_TOKEN_TTL_DAYS: z.coerce.number().int().positive().default(30),
  AI_SERVICE_URL: z.string().url().default('http://localhost:8000'),
  AI_SERVICE_TIMEOUT_MS: z.coerce.number().int().positive().default(5000),
  AI_SERVICE_API_KEY: z.string().default(''),

  // IANA timezone that defines the elders' calendar days ("today", day buckets, weekdays).
  // Instants stay UTC; only day boundaries depend on this. See common/utils/dateRange.ts.
  APP_TIMEZONE: z.string().default(DEFAULT_APP_TIMEZONE).refine(isValidTimeZone, 'APP_TIMEZONE must be a valid IANA timezone, e.g. Asia/Kolkata'),

  // --- Reminder engine (Phase 3) ---
  // How far ahead dose rows are generated from active schedules.
  DOSE_GENERATION_DAYS_AHEAD: z.coerce.number().int().min(1).max(14).default(2),
  // Grace period after a scheduled time before an unconfirmed dose is marked MISSED.
  MISSED_DOSE_GRACE_MINUTES: z.coerce.number().int().positive().default(60),
  // How often the background sweep (generate + missed-dose check) runs. Disabled in tests.
  REMINDER_SWEEP_INTERVAL_MINUTES: z.coerce.number().int().positive().default(15),

  // --- Medication safety (Phase 13) ---
  // Verified clinical reference data (daily limits, interactions, cautions). Validated at startup;
  // ships empty — see docs/medication-safety.md for the schema and review process.
  CLINICAL_REFERENCE_PATH: z.string().min(1).default('data/clinical-reference.json'),
  // How often every elder with active medicines gets a full periodic medication review.
  MEDICATION_REVIEW_INTERVAL_HOURS: z.coerce.number().int().min(1).max(168).default(24),

  // --- Wearables (Phase 14) ---
  // Local demonstrations only: synthetic, clearly-labelled health data and no real sync. Refused
  // in production (below) so demo data can never reach real health records.
  WEARABLE_DEMO_MODE: z.enum(['true', 'false']).default('false'),

  // --- Push notifications (FCM) ---
  // Firebase service-account JSON (raw or base64). Empty disables push: in-app notifications still work.
  FIREBASE_SERVICE_ACCOUNT_JSON: z.string().default(''),
  // How often due doses are checked to push a "time for your medicine" reminder to the elder.
  DOSE_REMINDER_INTERVAL_SECONDS: z.coerce.number().int().min(15).default(60),

  // --- Family calls (Phase 16) ---
  // WebRTC ICE servers handed to the app. Empty works on one machine / one Wi-Fi network; calls
  // across different networks need STUN and usually a TURN relay (e.g. self-hosted coturn).
  WEBRTC_STUN_URLS: z.string().default(''),
  WEBRTC_TURN_URLS: z.string().default(''),
  WEBRTC_TURN_USERNAME: z.string().default(''),
  WEBRTC_TURN_CREDENTIAL: z.string().default(''),
  // coturn static-auth-secret: when set, short-lived TURN credentials are generated per user.
  WEBRTC_TURN_SECRET: z.string().default(''),
  // Testing only: make every call go through the TURN relay (proves TURN works on one network).
  WEBRTC_FORCE_RELAY: z.enum(['true', 'false']).default('false'),
});

const parsed = schema.safeParse(process.env);
if (!parsed.success) {
  // Log only field names/messages, never values (may contain secrets).
  console.error('Invalid environment configuration:', parsed.error.flatten().fieldErrors);
  process.exit(1);
}
if (parsed.data.WEARABLE_DEMO_MODE === 'true' && parsed.data.NODE_ENV === 'production') {
  console.error('WEARABLE_DEMO_MODE=true is not allowed when NODE_ENV=production (demo data must never reach real health records).');
  process.exit(1);
}

if (parsed.data.WEBRTC_FORCE_RELAY === 'true' && !parsed.data.WEBRTC_TURN_URLS.trim()) {
  console.error('WEBRTC_FORCE_RELAY=true needs WEBRTC_TURN_URLS: with no TURN server no call could connect.');
  process.exit(1);
}

export const env = {
  ...parsed.data,
  wearableDemoMode: parsed.data.WEARABLE_DEMO_MODE === 'true',
  iceConfig: {
    stunUrls: parsed.data.WEBRTC_STUN_URLS,
    turnUrls: parsed.data.WEBRTC_TURN_URLS,
    turnUsername: parsed.data.WEBRTC_TURN_USERNAME,
    turnCredential: parsed.data.WEBRTC_TURN_CREDENTIAL,
    turnSecret: parsed.data.WEBRTC_TURN_SECRET,
    forceRelay: parsed.data.WEBRTC_FORCE_RELAY === 'true',
  },
  corsOrigins: parsed.data.CORS_ORIGINS.split(',')
    .map((s) => s.trim())
    .filter(Boolean),
};
export type Env = typeof env;
