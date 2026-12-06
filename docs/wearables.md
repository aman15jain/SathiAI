# Smartwatch & wearable health data (Phase 14)

Software integration only — no custom hardware. Data flow:

```
Smartwatch → its companion app (Samsung Health, Fitbit, Pixel Watch, Apple Watch…)
          → Google Health Connect (Android) / Apple Health (iOS)
          → SathiAI Flutter app (`health` package, READ only, with the elder's consent)
          → Node.js backend (/api/wearables — validation, dedupe, authorization)
          → PostgreSQL (Prisma)
```

No vendor SDKs, no deprecated Google Fit APIs. A watch's data is available to SathiAI only if its
companion app writes it to Health Connect / Apple Health. The Python AI service is not involved;
voice questions ("How many steps did I walk today?") are answered deterministically by Node from
the elder's own synced records.

## Metrics

Stored in one fixed unit each (`backend/src/modules/wearables/healthMetrics.ts`); the server
rejects any other unit, so units are never mixed.

| Group | Metrics |
|---|---|
| Heart | heart rate (bpm), resting heart rate, heart rate variability (ms) |
| Vitals | SpO2 (%), blood pressure systolic/diastolic (mmHg), respiratory rate, body temperature (°C), blood glucose (mg/dL) |
| Activity | steps (daily totals), walking & running distance (m), walking time, exercise time, active & total calories (kcal), floors climbed, workouts (type + duration) |
| Sleep | sleep sessions (start, end, duration), deep / light / REM / awake minutes |
| Body | weight (kg), BMI, VO2 max, water intake (L) |

A metric the connected device doesn't provide is shown as **"Not available from connected
device"** — never as 0. Each value is shown with its own **measurement time**; the **last sync
time** is shown separately. SathiAI never classifies a reading as normal/abnormal/safe and never
diagnoses; screens and voice answers say to contact a doctor if a reading worries the user.

## Consent, privacy and access

- The elder explicitly consents (checkbox) and chooses which metrics to share before the platform
  permission screen appears; only those metrics' READ permissions are requested. SathiAI never
  writes health data.
- **Caregivers** see an elder's wearable data only if (1) they have an ACCEPTED family link
  (`resolveElderScope`) **and** (2) the elder turned on "Share with my family caregivers" (off by
  default; `elder_wearable_settings`). Caregivers are read-only: they cannot connect, sync, change
  sharing or upload.
- **Disconnect** revokes the Health Connect permissions (Android) and stops syncing; already
  synced history is kept. On iOS the user turns access off in Settings ▸ Health ▸ Data Access
  (Apple provides no revoke API).
- Health data travels only over the app's authenticated HTTPS API; the database is the existing
  Postgres (encrypted at rest when hosted on Supabase).

## Sync

- First sync imports the last 30 days (90 with Health Connect history permission); later syncs
  read from the last successful sync minus one day of overlap.
- Each record's platform id (or a derived key) is its `dedupeKey`, unique per elder and origin, so
  re-syncing is harmless. Daily step totals come from the platform's own aggregation (removes
  phone+watch overlap) and update in place as the day goes on. When several sources report the
  same daily total, the summary uses the largest single source rather than adding them.
- Sync runs on **Sync Now**, when the elder opens the app, and when the app returns to the
  foreground if the last sync is over an hour old. The OS does not guarantee background execution,
  so the app does not claim continuous or real-time updates.
- A failed sync is reported (`POST /api/wearables/sync-failure`) and shown; the last *successful*
  sync time doesn't move, and the next sync retries the same window.

## API (`/api/wearables`, bearer token)

| Method & path | Who | Purpose |
|---|---|---|
| GET `/status?elderId=` | elder / sharing-enabled linked caregiver | connections, sharing flag, metric catalog, demo flag |
| GET `/summary?elderId=&days=1\|7\|30\|90` | same | latest readings, today's activity, heart rate today, last sleep with stages, daily trends, workouts, available/missing metrics |
| GET `/metrics/:metric?elderId=&days=` | same | full history of one metric |
| PUT `/sharing` | elder | `{ shareWithCaregivers }` |
| POST `/connect` | elder | `{ platform: HEALTH_CONNECT\|APPLE_HEALTH, grantedMetrics, consent: true }` |
| POST `/disconnect` | elder | `{ platform }` |
| POST `/sync` | elder | `{ platform, records[≤5000] }` → inserted / updated / duplicates / rejected (+ reasons) |
| POST `/sync-failure` | elder | `{ platform, error }` |
| POST `/demo/connect`, `/demo/reload` `{ reset? }` | elder, **demo mode only** | synthetic data |

## Database (migration `20261204000000_wearables`, additive)

`wearable_connections` (per elder & platform: status, granted metrics, consent time, last sync
status/time/error, sources), `elder_wearable_settings` (share with caregivers),
`health_records` (elder, origin REAL|DEMO, platform, metric, value, unit, start/end time, source
app, device, platform record id, dedupe key, metadata, synced at). New enum values:
`VoiceIntentType.HEALTH_STATUS` and four `AuditAction`s.

## Demo mode (no smartwatch needed)

`WEARABLE_DEMO_MODE=true` (backend env) turns on **synthetic, deterministic** demo data:
90 days of heart rate time series, resting HR, HRV, SpO2, steps, distance, walking/exercise time,
calories, floors, workouts, sleep sessions with stage breakdowns, respiratory rate, occasional
blood pressure, glucose, temperature, water, weekly weight/BMI/VO2 max. It is stored in the
database the first time an elder's health data is read and topped up hourly; disconnecting the demo
watch stops that. The app shows no
demo banner; readings keep their demo source name, and voice answers start with "This is demo data".

Separation guarantees:
- Records carry `origin` (REAL/DEMO), set only by the server. Demo mode reads only DEMO records;
  normal mode reads only REAL records.
- In demo mode the real `connect`/`sync` endpoints return 409; outside demo mode the demo
  endpoints don't exist (404).
- The server refuses to start with `WEARABLE_DEMO_MODE=true` and `NODE_ENV=production`.
- Demo reset deletes only DEMO rows. The demo scripts refuse any non-localhost database.

### Local run guide (Windows/macOS/Linux; no Docker, no Supabase, no watch)

Prerequisites: Node 20+, Flutter 3.44+, Chrome.

```bash
# Terminal 1 — throwaway local PostgreSQL (port 54329, data in backend/.demo-db). Leave it running.
cd backend
npm install
npm run demo:db

# Terminal 2 — migrations + demo accounts + 90 days of synthetic data, then the backend (port 4000)
cd backend
npm run demo:setup
npm run demo:dev

# Terminal 3 — the Flutter app in Chrome (port 8080 is allowed by .env.demo's CORS_ORIGINS)
cd frontend/elderly_care_app
flutter pub get
flutter run -d chrome --web-port 8080 --dart-define=API_BASE_URL=http://localhost:4000
```

The demo uses `backend/.env.demo` (created from `.env.demo.example`), never your real `.env`.
The Python AI service is **not required** for the wearable demo (other AI features will show
"unavailable").

- **Elder dashboard:** sign in as `demo.elder@sathi.local` / `DemoElder2026` → Home →
  "My Health & Wearables". Try Sync Now (reloads demo data), Reset demo data, the Week / Month /
  3-month trends, tapping a metric for its history, and the voice assistant ("How long did I sleep
  last night?").
- **Caregiver dashboard:** sign out, sign in as `demo.caregiver@sathi.local` / `DemoCare2026` →
  Home → "Wearable Health" section → Details.
- Re-running `npm run demo:setup` is safe (idempotent). To start completely fresh, stop
  `demo:db` and delete `backend/.demo-db`.

Alternative: any local PostgreSQL works — e.g. `docker compose up postgres`, then set
`DATABASE_URL`/`DIRECT_URL` in `backend/.env.demo` to it (it must stay on localhost).

## Platform setup & limitations

- **Android (Health Connect):** READ permissions for the metrics above plus
  `READ_HEALTH_DATA_HISTORY` are declared in `AndroidManifest.xml`; `MainActivity` extends
  `FlutterFragmentActivity`; minSdk 26. Android 13 and lower need the Health Connect app (the app
  offers to install it). Without the history permission Health Connect only returns 30 days.
  Publishing to Google Play requires Google's Health Connect declaration and a privacy policy
  (the `ViewPermissionUsageActivity` alias points at the main activity).
- **iOS (HealthKit):** usage descriptions are in `Info.plist` and `ios/Runner/Runner.entitlements`
  is provided; the **HealthKit capability must be enabled in Xcode** (Signing & Capabilities),
  which needs a Mac and an Apple developer account. iOS never reveals whether read access was
  granted, so an unshared type simply returns no data.
- **Web / desktop:** there is no platform health store; the app explains that connecting needs
  the Android/iPhone app. Demo mode works everywhere.
- Background sync is not guaranteed by either OS; SathiAI syncs when opened/resumed and on demand.
- Not every watch reports every metric, and data reaches SathiAI only after the companion app has
  synced it to Health Connect / Apple Health.
- Real-device behaviour (Health Connect / HealthKit permission dialogs and reads) could not be
  exercised in this development environment (no Android SDK / Mac); the mapping, sync logic,
  permissions handling and UI are covered by automated tests with platform fakes.
