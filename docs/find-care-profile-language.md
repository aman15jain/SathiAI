# Find Care, Edit Profile and Hindi (Phase 15)

Three features that were shown in the UI as "coming soon" or read-only placeholders.

## Find Care — the family's own care providers

The caregiver home's **Find Care** card used to be a "Coming soon" banner. It is now a working
phone book of the professionals a family **already uses** for one elder: their nurse,
physiotherapist, attendant, companion and so on.

SathiAI does **not** list, recommend, rate, price, verify or book providers. Everything shown was
typed in by a linked caregiver, and every screen says so. A new elder's list is empty.

| Who | Can |
|---|---|
| Linked caregiver (ACCEPTED family link) | see, add, edit and remove the elder's providers |
| Elder | see their own list read-only (Home ▸ **My care team**), call / WhatsApp |
| Anyone else | nothing (403 on list/create, 404 on by-id changes so ids can't be probed) |

Each provider has: type of care (Nursing, Elder care, Physiotherapy, Companion, Other), name,
phone, and optional agency/clinic, visit times (free text such as "Mon, Wed, Fri at 10 am",
never used to schedule anything) and notes. **Call** opens the phone dialer. **WhatsApp** is
offered only when the number includes a country code (`+91 …`), because a local number can't be
turned into a WhatsApp link without guessing the country. One elder can have at most 50 providers.

Caregiver home: tapping a service tile (e.g. *Nursing Care · 1 saved*) opens the list filtered to
that service; **Add** opens the form with that service preselected.

### API (`/api/care-providers`, bearer token)

| Method & path | Who | Purpose |
|---|---|---|
| GET `/?elderId=` | elder (own, no elderId) / linked caregiver | `{ providers: [...] }` sorted by type, name |
| POST `/` | caregiver | `{ elderId, serviceType, name, phone, organization?, visitSchedule?, notes? }` → 201 |
| PATCH `/:id` | caregiver | any of the fields; `''` or `null` clears an optional field |
| DELETE `/:id` | caregiver | 204 |

Unknown fields (e.g. `rating`, `price`) are rejected with 400. Changes are audited
(`CARE_PROVIDER_ADDED/UPDATED/REMOVED`, with field names only, never values).

## Edit Profile

Profile ▸ **Edit Profile** (both roles) changes the full name, an optional phone number and the
language. Email and role can't be changed here. `PATCH /api/users/me` accepts
`{ fullName?, phone?, preferredLanguage? }`; an empty `phone` clears it, only `en` and `hi` are
accepted as languages, and unknown fields are rejected. The app sends only the fields that
changed. Audited as `PROFILE_UPDATED` with field names only.

## Language: English and हिन्दी (Hindi)

Settings ▸ **Language** (and Edit Profile) saves `preferredLanguage` to the account; the whole app
switches immediately and stays in that language on every device the user signs in on.

Translated (`frontend/elderly_care_app/lib/core/l10n/app_strings.dart`): the bottom navigation,
the elder's Home, Emergency/SOS, the voice assistant, Today's Schedule, My Medicines, Profile,
Edit Profile, Settings and the care-team screens. Material widgets (dialogs, date pickers,
tooltips) use Hindi too. **Still English:** medicine safety, wearables, games, the add-medicine
form, family links, notifications and the caregiver dashboard — the language note in Settings
says so.

Voice in Hindi: speech recognition uses `hi_IN`, text-to-speech `hi-IN`, and the backend answers
in Hindi for medicine status, SOS, side-effect reports and — new in this phase — wearable
questions ("आज मैं कितने कदम चला?", "कल रात कितनी नींद आई?", "मेरी दिल की धड़कन कितनी है?").
Hindi health answers follow the same rules as English: recorded values with their time, plainly
saying when data is missing, never judging a reading, and always the "contact your doctor" line
for vitals. Other Hindi questions go to the AI assistant with `language: hi`.

## Database (migration `20261205000000_profile_care_providers`, additive)

New enum `CareServiceType`, new table `care_providers` (elder, added-by caregiver — kept as null
if that account is deleted —, type, name, phone, organization, visit schedule, notes), nullable
`phone` on `elder_profiles` and `caregiver_profiles`, and four new `AuditAction` values. Nothing
existing is changed or dropped.

Applied to the **local demo database only**. Before applying it to Supabase, take and verify a
backup first (as for the earlier migrations); the wearables migration `20261204000000_wearables`
is also still pending there.

## Also changed

The caregiver welcome screen showed "10,000+ Families Trust Us", an unverified figure from the
design. It now shows a true product fact ("हिन्दी + English · Voice assistant").

## Local demo database encoding

The embedded demo PostgreSQL on Windows was created with the WIN1252 code page, which cannot store
Hindi text (voice transcripts failed with error `22P05`). `npm run demo:db` now creates new
clusters and the demo database as UTF-8 (like Supabase), and warns if an existing demo database
isn't. The demo now uses the database `sathi_demo_utf8` (`backend/.env.demo` and
`.env.demo.example`); the old `sathi_demo` database was left in place, untouched.
