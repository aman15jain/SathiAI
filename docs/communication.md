# Family calls and chat

In-app voice calls, video calls and messages between an elder and the family members they have
an **ACCEPTED** family link with. It sits alongside, and does not replace, the SOS flow and
emergency-contact phone calls.

## Architecture

```
Flutter  --REST-->  Node /api/communication   (contacts, history, messages, ICE servers)
Flutter  <-Socket.IO->  Node gateway          (ringing, signalling, live messages, presence)
Flutter  <==WebRTC (flutter_webrtc)==> Flutter   audio/video peer to peer, or via TURN
Node     -->  PostgreSQL (Prisma)             metadata only: direct_messages, call_sessions
```

No new microservice: the Socket.IO gateway runs inside the existing Node server
(`backend/src/modules/communication/communication.gateway.ts`).

- **Authentication:** the socket handshake carries the JWT access token; its expiry is checked on
  every event (an expired token gets `401`, and the app refreshes it and reconnects).
- **Authorisation:** every call, signal and message re-checks the ACCEPTED link in both
  directions. Strangers get `403`; someone else's call id gets `404`, so ids cannot be probed.
  Revoking the link stops communication immediately.
- **Validation and limits:** payloads are zod-validated (messages ≤ 1000 characters, signals
  ≤ 64 KB), with a per-socket rate limit of 200 events per 10 seconds.
- **Recording:** none. Only call metadata (who, when, audio/video, status, duration) and message
  text are stored. There is no recording feature, so it is off by default and cannot be enabled.

## Call lifecycle

1. The caller sends `call:start {calleeId, media}`. The app asks "Call Asha?" first; the voice
   assistant asks too.
   - The callee is offline: the call is recorded as MISSED (`UNAVAILABLE`) and the callee gets
     a missed-call notification. The caller is told honestly that it could not ring.
   - Either person is already on a call: `409` (busy, recorded as missed).
2. The callee's app receives `call:incoming` and opens the incoming-call screen wherever the user
   is. If nobody answers within 45 seconds the call becomes MISSED and notified.
3. The callee answers with `call:accept` (opening the mic, and the camera for video), or declines
   with `call:reject`. Other devices of the callee get `call:answered-elsewhere`.
4. The caller receives `call:accepted` and sends a WebRTC offer, and the callee replies with an
   answer. ICE candidates follow (`call:signal`, kinds `offer` / `answer` / `ice` / `renegotiate`).
5. The screen says "Connecting…" until WebRTC reports the connection is up. Only then does it
   show the running duration. A simulated or signalling-only call is never shown as connected.
6. Either side sends `call:end`. A dropped socket has 15 seconds to come back: on reconnect the
   server sends `call:resume` and the caller restarts ICE; otherwise the call ends as FAILED
   (`CONNECTION_LOST`). A call the app lost track of (e.g. the app restarted) is ended, not faked.

In-call controls: mute, speaker, camera on/off, switch camera, end. Permission refusal ends the
call with a clear message ("Sathi needs the camera and microphone…").

## Chat

`message:send` (with an HTTP fallback), `message:new`, and `message:read` read receipts.

- **Ticks:** sending (clock), sent (✓), delivered (✓✓) when the recipient's app is connected or
  next opens, and read (blue ✓✓).
- **Unread counts** appear on the Family Calls & Chat tile (elder home), the Family Chat quick
  action (caregiver home), and each contact.
- **Voice messages** (audio clips) are not implemented. Voice can *dictate* a text message: "send
  a message to my caregiver saying…", confirmed before sending.

## Screens

- **`/connect` Family Calls & Chat:** contacts with online status, last message, unread badge
  and Call / Video / Chat buttons; recent and missed calls.
- **`/connect/chat/:userId`:** the conversation, with call and video buttons in the app bar.
- **`/connect/call`:** incoming, ringing and active call. It opens automatically.
- **Family screen:** each accepted link also gets Call / Video / Chat buttons.

## Known limits (honest)

- **No background ringing.** Calls ring only while the callee has the app open (foreground or a
  browser tab). Ringing a closed app needs push notifications plus CallKit (iOS) or
  ConnectionService (Android), which are not built. Missed calls are still recorded and
  notified in the app.
- **Speaker toggle** works on Android/iOS; browsers choose their own output device.
- **Video quality** is capped at 640×480 to suit elderly users' phones and networks.

## Local demo (two accounts, two sessions)

```bash
cd backend
npm run demo:db && npm run demo:setup   # once (see docs/voice-assistant.md)
npm run demo:dev                        # API + Socket.IO on http://localhost:4000
npm run demo:voice                      # optional: scripted signalling and chat check
```

Run the web app (`flutter run -d chrome --dart-define=API_BASE_URL=http://localhost:4000`).

- Sign in as `demo.elder@sathi.local` / `DemoElder2026` in one browser window.
- Sign in as `demo.caregiver@sathi.local` / `DemoCare2026` in a **second browser or incognito
  window** (separate storage).
- Call, video call or chat between them. Browsers allow camera and mic on `http://localhost`.
- On the same machine or LAN, no STUN/TURN server is needed; host candidates connect directly.

`npm run demo:voice` checks ringing, signalling relay, hang-up, history and live messages. No
audio/video flows in that script, and it says so. Use the two browser windows for a real call.

## Calls across different networks: STUN/TURN

STUN lets peers discover their public address. It is enough for many home networks, but not for
symmetric NATs or mobile carriers, which need a **TURN relay**. Configure in `backend/.env`:

```
WEBRTC_STUN_URLS=stun:stun.l.google.com:19302
WEBRTC_TURN_URLS=turn:turn.example.org:3478?transport=udp,turn:turn.example.org:3478?transport=tcp,turns:turn.example.org:5349
WEBRTC_TURN_SECRET=<long random secret shared with coturn>
```

With `WEBRTC_TURN_SECRET`, `GET /api/communication/ice-servers` returns short-lived coturn REST
credentials:

- username: `<expiry>:<userId>`
- credential: HMAC-SHA1 of the username, base64.

No long-lived TURN password ever reaches the app. Alternatively set a static
`WEBRTC_TURN_USERNAME` / `WEBRTC_TURN_CREDENTIAL` pair (both are required).

`docker-compose.prod.yml` has a ready coturn service (`--profile turn`, host networking, TLS,
private peer ranges denied). It needs `WEBRTC_TURN_SECRET`, `TURN_REALM` (the TURN host name, with
a certificate under `TURN_CERT_DIR`, default `/etc/letsencrypt`) and `TURN_EXTERNAL_IP`:

```bash
docker compose -f docker-compose.prod.yml --profile turn up -d coturn
```

Or a hand-written `/etc/turnserver.conf`:

```
listening-port=3478
tls-listening-port=5349
fingerprint
use-auth-secret
static-auth-secret=<same secret as WEBRTC_TURN_SECRET>
realm=turn.example.org
cert=/etc/letsencrypt/live/turn.example.org/fullchain.pem
pkey=/etc/letsencrypt/live/turn.example.org/privkey.pem
no-cli
no-multicast-peers
denied-peer-ip=10.0.0.0-10.255.255.255
denied-peer-ip=172.16.0.0-172.31.255.255
denied-peer-ip=192.168.0.0-192.168.255.255
```

Open UDP/TCP 3478, TCP 5349, and the relay port range (default 49152–65535/UDP). Production also
needs HTTPS/WSS for the API: browsers only allow camera and mic on secure origins (or
localhost).

### Proving the TURN server works

Three steps, from cheapest to most realistic.

**1. `npm run turn:check` (seconds, no devices).** From `backend/`, this reads `WEBRTC_TURN_*` from
`.env` (or `--env .env.demo`, or `--url turn:host:3478`). It mints the same short-lived
credentials the app gets, then sends a STUN Binding and a TURN Allocate over UDP. It prints your
public address and the relay address coturn granted, then releases the relay.

- A `401` means the backend secret and coturn's `static-auth-secret` differ.
- A timeout means a firewall, the wrong port, or coturn is down.
- The secret is never printed.

**2. Force every call through the relay.** Set `WEBRTC_FORCE_RELAY=true` in `backend/.env`.

- `GET /api/communication/ice-servers` then returns `"iceTransportPolicy": "relay"`, and the app
  creates its peer connections with `iceTransportPolicy: 'relay'`.
- Direct and STUN paths are disabled, so a call only connects if TURN works, even when both
  devices share one Wi-Fi.
- The backend refuses to start if this is on but `WEBRTC_TURN_URLS` is empty.
- This is a testing switch. Leave it `false` in production, where direct paths are cheaper and
  faster; `docker-compose.prod.yml` pins it to `false`.

**3. `npm run turn:call-test` (a real call between two browsers).** This runs a real WebRTC call
between two separate headless Chrome processes:

- signalled by the Socket.IO gateway (`call:start` → `call:accept` → offer/answer/ICE),
- using the ICE config the server hands to each user,
- with a synthetic camera (animated canvas) and microphone (tone).

It passes only if both sides decode video frames and receive audio. With relay forced, the
selected candidate pair must also be a TURN relay. Then it ends the call.

```bash
npm i --no-save puppeteer-core      # once; drives your installed Chrome, downloads no browser
npm run turn:call-test              # http://localhost:4000 with the demo accounts
node scripts/turn-call-test.mjs --base https://api.example.org --chrome /usr/bin/google-chrome \
  --caller-email ... --caller-password ... --callee-email ... --callee-password ...
```

The accounts must be linked (caregiver ↔ elder or family). Use test accounts only: the call is
recorded in their call history.

**Local relay for steps 1–3.** `docker-compose.yml` has a development coturn: plain TURN on
3478, with relay ports 49160–49200/udp so Docker Desktop can publish them. Use the same secret in
the backend:

```bash
docker compose --profile turn up -d coturn        # uses WEBRTC_TURN_SECRET from the root .env
# backend env: WEBRTC_TURN_URLS=turn:127.0.0.1:3478  WEBRTC_TURN_SECRET=<same>  WEBRTC_FORCE_RELAY=true
```

Verified result (6 Dec 2026), using the local coturn and the demo backend with relay forced:

- `turn:check` was granted a relay, and a wrong secret got `401`.
- `turn:call-test` passed: each browser decoded about 120 video frames and about 16 KB of audio
  in 4 s, and both selected pairs were `relay/udp <-> relay`.

This proves the app's signalling, credentials and relay path end to end. Real phones on
different networks still need checking with the list below.

### Two-device check across networks (manual)

Needs a TURN server reachable from the internet (production coturn above) and the API on
HTTPS/WSS, or reachable from both phones.

1. `npm run turn:check` against the public TURN host passes from a machine outside its network.
2. Backend: `WEBRTC_TURN_URLS` lists `turn:…?transport=udp`, `turn:…?transport=tcp` and
   `turns:…:5349`; `WEBRTC_TURN_SECRET` matches coturn; `WEBRTC_FORCE_RELAY=true` for this test.
3. Install the app on two phones (Android APK from CI or `flutter build apk`, see
   [Builds](#builds)), built with `--dart-define=API_BASE_URL=https://<your api>`.
4. Phone A on mobile data (Wi-Fi off). Phone B on home or office Wi-Fi. Sign in with two linked
   test accounts.
5. Voice call A → B: rings on B (app open), answer, and both hear each other. Mute and speaker
   work. Hang up, and both return; history shows the call.
6. Video call B → A: both see each other. Camera off/on and switch camera work. Lock one phone
   for 10 s and unlock: the call resumes or ends cleanly.
7. Turn Wi-Fi off on B mid-call. It may drop, but it must end cleanly on both sides, never
   freeze as "connected".
8. Watch coturn's log for `session ... usage` lines with both phones' addresses: the media went
   through the relay.
9. Set `WEBRTC_FORCE_RELAY=false` again and repeat step 5: the call still connects (directly
   where it can).

## Builds

- **Android, locally.** Install the Android SDK command-line tools. Accept the licences yourself
  (they are a legal agreement), then install the packages and point Flutter at them. Example with
  everything on `D:`:

  ```powershell
  $env:JAVA_HOME = 'D:\DevTools\jdk21'
  D:\DevTools\android-sdk\cmdline-tools\latest\bin\sdkmanager.bat --sdk_root=D:\DevTools\android-sdk --licenses
  D:\DevTools\android-sdk\cmdline-tools\latest\bin\sdkmanager.bat --sdk_root=D:\DevTools\android-sdk "platform-tools" "platforms;android-36" "build-tools;36.0.0"
  flutter config --android-sdk D:\DevTools\android-sdk --jdk-dir D:\DevTools\jdk21
  $env:GRADLE_USER_HOME = 'D:\DevTools\gradle'   # optional: keeps the Gradle cache off C:
  flutter build apk --debug --dart-define=API_BASE_URL=http://<your PC's LAN IP>:4000
  ```

  A phone cannot reach `localhost` on your PC: use its LAN IP (same Wi-Fi), or the public HTTPS
  API for the cross-network test.
- **Android, CI.** The `flutter` job in `.github/workflows/ci.yml` builds a debug APK and uploads
  it as the `sathi-debug-apk` artifact (kept 14 days). Set the repository variable
  `SATHI_TEST_API_URL` (Settings → Secrets and variables → Actions → Variables) to the API the
  test phones should use.
- **iOS.** Needs macOS and Xcode, so it cannot be built on Windows. The `flutter-ios` CI job on
  `macos-latest` runs `flutter build ios --debug --no-codesign`. That proves it compiles,
  including the WebRTC pods (`ios/Podfile`, iOS 15+). Installing on an iPhone needs an Apple
  developer account and signing on a Mac (`open ios/Runner.xcworkspace`, set the team, run).

## Data model (migration `20261206000000_voice_automation_communication`, additive)

- `direct_messages`: sender, recipient, body, delivered_at, read_at, created_at.
- `call_sessions`: caller, callee, media `AUDIO|VIDEO`, status
  `RINGING|ONGOING|ENDED|MISSED|REJECTED|CANCELLED|FAILED`, end_reason, answered_at, ended_at.
- New `NotificationType.MISSED_CALL`, `AuditAction.VOICE_ACTION_CONFIRMED`, and new
  `VoiceIntentType` values.

## Platform permissions

- **Android:** `RECORD_AUDIO`, `CAMERA`, `MODIFY_AUDIO_SETTINGS`, `BLUETOOTH_CONNECT` (camera
  hardware optional).
- **iOS:** `NSMicrophoneUsageDescription`, `NSCameraUsageDescription`.

Permissions are requested at the moment a call starts or is answered, never at app launch.

## Tests

- `backend/tests/communication.routes.test.ts`: REST API, link enforcement, validation, ICE
  credentials, relay-only policy.
- `backend/scripts/turn-check.mjs` and `backend/scripts/turn-call-test.mjs`: live TURN checks
  (see above). They are not part of `npm test` because they need a running coturn and Chrome.
- `backend/tests/communication.gateway.test.ts`: real Socket.IO clients for ring, accept,
  signal, end, decline, missed/offline with notifications, strangers refused, live messages and
  read receipts, and reconnect within and beyond the grace period.
- `frontend/elderly_care_app/test/communication_flow_test.dart`: connection lifecycle, outgoing
  call with confirmation, incoming video call, decline, offline callee, refused camera, chat
  ticks, Family-screen buttons, logout.
