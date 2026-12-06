# Voice assistant ("Sathi")

A conversational, Alexa-style assistant that can reach every module of the app by voice, in
English, Hindi and Hinglish, while every medical, authorisation and emergency decision stays
deterministic. It upgrades the Phase 7 voice layer; `POST /api/voice/process` still works
unchanged.

## How a turn works

```
Flutter (push-to-talk or typing)
  -> POST /api/voice/transcribe (Sarvam saaras:v4 via Node and Python), or the phone's own STT
  -> POST /api/voice/command { transcript, language?, sessionId? }
     Node: parseUtterance -> red-flag symptom check -> pending confirmation / slot answer
           -> routeCommand (deterministic) -> handler (checks role + ACCEPTED family link)
           -> optional Python AI for GENERAL_QUESTION / medicine information only
  <- { response, action, expectsReply, awaiting, options, refresh, sessionId, ... }
Flutter speaks the reply (POST /api/voice/speak, Sarvam bulbul:v4-flash, or the phone's own
voice) and runs only allow-listed actions.
```

- **The LLM never executes anything.** It is only asked general and medicine-information
  questions, its answer is always returned as `type: "information"` with `action: null`, and the
  Python service never receives database credentials or user ids (Node resolves the elder scope
  and passes only the text it needs).
- **The command router** (`backend/src/modules/voice/assistant/commandRouter.ts`) is pure
  regex/keyword code: categories `MEDICINE_QUERY`, `MEDICINE_STATUS`, `DOSE_ACTION`,
  `REMINDER_MANAGEMENT`, `HEALTH_QUERY`, `WEARABLE_QUERY`, `ACTIVITY_QUERY`, `GAME_CONTROL`,
  `CAREGIVER_QUERY`, `NAVIGATION`, `EMERGENCY_SOS`, `CALL_CONTACT`, `COMMUNICATION`,
  `PROFILE_SETTINGS`, `SIDE_EFFECT_REPORT`, `CONVERSATION_CONTROL`, `GENERAL_QUESTION`, `UNKNOWN`.
- **The dispatcher** (`voiceAssistant.service.ts`) validates and executes every permitted action
  itself, re-checking permissions at execution time, and audits confirmed actions
  (`VOICE_ACTION_CONFIRMED`). Elder turns are logged to `voice_interactions` (text and intent,
  never audio).

## What you can say (examples)

| Area | Examples |
|---|---|
| Medicines | "What medicines do I take today?", "Did I take my BP medicine?", "Which doses did I miss?", "What is Metformin for?", "Side effects of amlodipine", "Show my prescription for Metformin", "Open medicine safety", "Medicine history" |
| Doses | "I took my morning medicine" → *confirm* → marked taken. "I skipped Vitamin D" → *confirm*. |
| Reminders | "When is my next medicine?", "Change my Metformin reminder" → *confirm* → opens that medicine's screen (times are never changed by voice). |
| Wearables | "How many steps today?", "Aur kal?", "Mera heart rate batao", "मेरी नींद की रिपोर्ट दिखाओ", "Show my sleep" |
| Games / activity | "Open games", "Start Memory Match", "How do I play pattern recognition?", "How did I do in my games?", "My activity this week" |
| Family | "Call my daughter", "Video call my caregiver", "Open family chat", "Send a message to my caregiver saying I need help", "Answer", "Reject the call", "End call" |
| Navigation | "Go home", "Go back", "Open settings", "Open emergency contacts", "Open my care team" |
| Settings | "Hindi mein baat karo" / "Switch to English" → *confirm* |
| Conversation | "Stop", "Repeat that", "Cancel", "Yes", "No", "The second one" |
| Caregivers | "Summary for Rose", "Did Rose miss any doses?", "Any safety alerts?", "Open Rose's health dashboard", "Rose's adherence this week" |
| Emergency | "Help, I fell" → opens the SOS confirmation screen only |

## Sarvam AI and Gemini

One screen and one endpoint, whichever provider answers. Keys live only in `agentic-ai/.env`.

- **Speech:** the app asks `GET /api/voice/speech-status`. If Sarvam is configured it sends a short
  in-memory clip (16 kHz WAV, 25 s at most, never sent if only silence was heard) and plays back
  MP3. If Sarvam is off, or for a minute after a failure, the phone's own engines are used. Audio
  passes through Node and Python to Sarvam AI and is not stored or logged by Sathi.
- **Chat:** `CHAT_PROVIDER=auto` uses Sarvam (`sarvam-105b-conversations`) when its key is set and
  Gemini otherwise; `sarvam` or `gemini` chooses the first one to try. With
  `CHAT_FALLBACK_ENABLED=true` the other answers if the first fails or times out.
- **Medicine questions** always go through the existing RAG retrieval and deterministic checks,
  with either provider. Embeddings are untouched, so nothing is re-embedded.
- **Health problems** ("I have asthma", "acidity ki dawai batao"): the model gives everyday care
  advice. Medicines are added as fixed text from a short list per problem (`app/agents/conditions.py`),
  only when the knowledge base documents that use, never one that matches a recorded allergy. The
  list and the urgent-sign wording need a clinician's review before production use.
- **Free conversation** is checked too: an answer containing a medicine name, a dose, an unsafe
  claim or a claim to have done something ("I have called...") is discarded.
- **Follow-ups:** only earlier free-conversation turns are sent to the model as history, never app
  data or medicine answers.

## Safety rules (enforced in Node, covered by tests)

1. **No autonomous medical changes.** Starting, stopping or changing a medicine, dose or
   prescription is refused with a pointer to the doctor ("Increase my metformin dose", "Stop
   taking X", "How much should I take?" are all refused). Reminder times are not changed by voice.
2. **Explicit confirmation** before marking a dose, changing the app language, calling, video
   calling or sending a message, and before opening a reminder for editing. The pending action
   expires after 60 seconds.
3. **An unclear answer never executes.** Only an utterance made entirely of yes-words (or
   no-words) counts; anything else asks once more, then drops the action. A new clear command
   also drops it.
4. **SOS is never triggered by interpretation.** `TRIGGER_SOS` only opens the existing SOS
   screen, where the elder presses the button. Red-flag symptoms (chest pain, can't breathe,
   fainting…) are checked before anything else and open the SOS screen (elder) or the alerts
   screen (caregiver). "Send a message saying I need help" sends a message (after confirmation)
   and reminds the user to say "emergency" for SOS.
5. **Caregivers** can only ask about elders with an ACCEPTED family link (resolved by name; a
   wrong name gets "I couldn't find that person", never another family's data). Caregivers
   cannot mark doses.
6. **Wearables:** only the elder's own authorised data (or shared data for a linked caregiver).
   Missing data ("I don't have step data for today") is distinct from zero ("0 steps"). Demo data
   is announced as demo data. Vital signs are reported, never judged as normal or safe.
7. **AI failure** gives an honest "I can't answer that right now" — never a guess.

## Conversation context

`ConversationStore` keeps one short conversation per **logged-in user id** (taken from the JWT,
never from the request body): the last topic (for "aur kal?"), a pending confirmation, or a
question awaiting an answer. It expires after 3 minutes idle; a `sessionId` that does not belong
to the current conversation starts a fresh one. Contexts therefore never leak between accounts
or elders. The store is in memory: a multi-instance deployment needs sticky sessions or a shared
store (e.g. Redis) behind the same interface.

## Languages

`parseUtterance` detects the speaking style: Devanagari → Hindi (replies in Hindi, TTS `hi-IN`);
romanised Hindi markers ("kal", "dawai", "batao", "maine"…) → Hinglish (replies in Hinglish, TTS
`en-IN`); otherwise English. English speech recognition uses `en_IN`, which handles Hinglish
words far better than `en_US`. Hinglish AI questions are rewritten to English for the knowledge
base. The wake word "Sathi"/"साथी" at the start of an utterance is ignored.

## Flutter experience

`lib/features/voice/presentation/voice_screen.dart`:

- Greeting, four quick actions (medicine, health, bookings, more services), an English/Hindi
  switch that saves the account language, and a text box that is always visible.
- Big animated mic: idle / listening (live waveform from the mic level) / thinking / speaking
  states, with a live-region status label for screen readers.
- Chat bubbles (kept in memory until Start over or sign-out), a partial transcript when the
  phone's own recogniser is used, and on-screen Yes/No buttons and
  option chips for confirmations and choices.
- Stop, Repeat, Start over. Tapping the mic while it listens sends what was said; tapping it
  while it thinks or speaks interrupts it and listens.
- After a question the mic reopens automatically **at most twice in a row**; otherwise it only
  listens when tapped.
- Clear messages for a denied microphone permission, no speech recognition, or no network.
- `VoiceActionExecutor` runs only `NAVIGATE` (allow-listed screens, ids re-validated as UUIDs),
  `GO_BACK`, `TRIGGER_SOS` (opens `/emergency`), `CALL_CONTACT` (phone dialer), `START_CALL` /
  `ANSWER_CALL` / `REJECT_CALL` / `END_CALL` (family calls), `STOP_SPEAKING` and
  `PROFILE_UPDATED`. Anything else is ignored. `refresh` reloads doses/messages after a change.

**Wake word:** not enabled. Push-to-talk always works. An always-on wake word would need
continuous background microphone access, which this app does not do; a future opt-in wake word
must stay within platform limits (foreground only, explicit consent, on-device detection).

## Local demo

```bash
cd backend
npm run demo:db      # terminal 1: throwaway PostgreSQL on localhost:54329 (leave running)
npm run demo:setup   # migrate + seed: demo accounts, 90 days of synthetic wearable data,
                     # three medicines named "(Demo)" labelled DEMO DATA, today's doses
npm run demo:dev     # terminal 2: API on http://localhost:4000 (WEARABLE_DEMO_MODE=true)
npm run demo:voice   # terminal 3: repeatable scripted conversation + call/chat checks
```

Accounts: `demo.elder@sathi.local` / `DemoElder2026` and `demo.caregiver@sathi.local` /
`DemoCare2026` (linked, ACCEPTED). Every demo script refuses a non-localhost database or server
and `NODE_ENV=production`, so demo data cannot reach a real database.

Then run the app (`flutter run -d chrome --dart-define=API_BASE_URL=http://localhost:4000`), sign
in as the elder and tap **Talk**.

## Tests

- `backend/tests/unit/commandRouter.test.ts`: routing in English/Hindi/Hinglish, refusals,
  confirmations, ambiguity, SOS words.
- `backend/tests/voiceAssistant.routes.test.ts`: multi-turn flows over HTTP: dose
  confirmation/cancel, unclear answers, caregiver authorisation, AI failure, navigation, messages
  and calls.
- `backend/tests/unit/voiceAssistant.test.ts`: wearables (missing vs zero, demo label, Hindi),
  context expiry and session isolation, interaction logging.
- `frontend/elderly_care_app/test/voice_assistant_test.dart` and `voice_flow_test.dart`: the
  screen, confirmations, capped auto-listen, permission denial, typed input, Hindi TTS,
  navigation and call actions, and the route allow-list.
- `agentic-ai/tests/test_sarvam.py`, `backend/tests/unifiedAssistant.routes.test.ts` and
  `frontend/elderly_care_app/test/cloud_speech_test.dart`: speech, provider fallback, RAG
  enforcement and the new commands. Sarvam is faked; no test calls the real API.
