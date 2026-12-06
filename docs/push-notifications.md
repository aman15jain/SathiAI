# Push notifications (FCM)

| Who | Gets a push when |
|---|---|
| Elder | a dose becomes due (`DOSE_DUE`); a family member calls (`INCOMING_CALL`) |
| Caregiver | the elder sends an SOS (`EMERGENCY_SOS`); a dose is missed (`MISSED_DOSE`); a call goes unanswered (`MISSED_CALL`); a call comes in (`INCOMING_CALL`) |

Every push is best effort. The in-app notification row (`GET /api/notifications`) and the Socket.IO events stay
the source of truth; a push failing never fails an SOS, call or reminder.

## One-time Firebase setup
1. Firebase console → create a project → add an **Android app** with package `com.eldercare.elderly_care_app`.
2. Download `google-services.json` into `frontend/elderly_care_app/android/app/` (gitignored — never commit it).
3. Project settings → Service accounts → **Generate new private key**. Put the JSON (raw or base64) in the
   backend's `FIREBASE_SERVICE_ACCOUNT_JSON` env var (Render → Environment).
4. Rebuild the APK with `--dart-define=API_BASE_URL=...`. Without `google-services.json` the app still builds; push is just off.

## How it works
- App: after login `PushService` asks notification permission, gets the FCM token and `POST /api/notifications/devices`.
  On logout it `DELETE`s the token first, so a shared phone never receives the previous user's alerts.
- Backend: `NotificationsService.notify` stores the row then calls `pushToUser`; `DoseReminderService` (every
  `DOSE_REMINDER_INTERVAL_SECONDS`) pushes due doses once and marks them `REMINDED`; `startCall` pushes incoming calls.
  Tokens FCM reports as dead are deleted.
