# Medication safety & evidence-backed medicine RAG (Phase 13)

This phase upgrades the existing medicine RAG and adds deterministic medication safety
monitoring. It changes no unrelated feature and keeps the architecture:
Flutter → Node.js (auth, authorization, all DB access, **all safety decisions**) → PostgreSQL;
Node.js → internal HTTP → Python agentic-ai (retrieval and wording only; no DB credentials;
`AgentResponse.action` is still typed `None`).

## Non-negotiable rules

1. **No clinical number is invented.** Daily limits, interactions, kidney/liver/age cautions and
   documented adverse effects come only from `backend/data/clinical-reference.json`, and only
   from entries with `verification.status = "VERIFIED"` and a named reviewer. The file
   **ships empty** — until a clinician adds verified entries those checks report
   "not performed", never "safe".
2. **There is no SAFE status.** Statuses are `URGENT`, `CONCERNS_FOUND`, `INCOMPLETE`,
   `NO_ISSUES_DETECTED`; every status is shown with the caveat that the app cannot confirm a
   medicine is safe. Missing information makes a result `INCOMPLETE`, never better.
3. **The LLM never decides anything.** Safety results are computed by
   `backend/src/modules/medicationSafety/safetyRules.ts` (pure functions). The LLM only rewords
   retrieved text, and its output is discarded if it adds a dose figure or a safety claim
   (`agentic-ai/app/rag/chain.py::validate_generated_answer`).
4. **Emergencies are never delayed.** Red-flag symptoms / possible overdose are detected
   synchronously before anything else (voice, side-effect reports, and typed AI questions) and
   answered with escalation instructions (112 / 108, SOS). No retrieval or AI call happens first.
5. **Only confirmed doses count.** A dose counts as taken only when the elder confirmed it
   (`TAKEN` + `respondedAt`). A reminder is never treated as a dose swallowed.
6. **Never** advise doubling a missed dose, never suggest stopping/changing a prescribed
   medicine, never present a reported symptom as caused by a medicine.
7. **Copyrighted sources stay out until licensed.** See "PDF ingestion" below.

## What the safety engine checks

Runs when a medicine is added/updated/removed, a schedule or prescription changes, the health
profile or allergies change, a dose is confirmed TAKEN/SKIPPED, a sweep marks doses MISSED, a
side effect is reported, on demand ("Check again now"), and in a periodic review
(`MEDICATION_REVIEW_INTERVAL_HOURS`, default 24, plus once ~30 s after start-up).

| Check | Needs | Without the data |
|---|---|---|
| Composition / details recorded | — | `MISSING_CLINICAL_INFO` (info) |
| Duplicate active ingredient across medicines | recorded composition | partial |
| Prescription match (name, strength with mg/g/mcg conversion, amount per dose) | recorded prescription | partial |
| Dose frequency vs prescription; schedule vs prescriber's stated daily maximum | prescription | partial |
| Planned daily total vs **verified** daily limit | verified reference | not performed |
| Confirmed intake (last 24 h): more doses than prescribed, above prescribed max, above verified limit, repeated dose of same ingredient within 60 min | confirmed doses | — |
| Allergy match (name/ingredient; drug-class groups only via verified data) | recorded allergies | not performed |
| Interactions | **verified** interaction pairs | not performed |
| Kidney / liver / age cautions | health profile + verified guidance | partial |
| Repeated missed doses (2 in a row or 3 in 7 days) | dose history | — |

Concerns are stored in `medication_concerns`. A `fingerprint` keeps one row per issue across
re-checks; configuration concerns auto-resolve when no longer detected; event concerns (confirmed
overdose, side-effect reports, missed doses) wait for a person. A person's resolution is not
re-raised unless the underlying facts change. New WARNING/URGENT concerns notify every linked
caregiver (`MEDICATION_SAFETY` notifications). Thresholds in `safetyRules.ts`
(`REPEAT_DOSE_WINDOW_MINUTES`, missed-dose thresholds) are monitoring heuristics for alerting a
person, not clinical limits.

## Clinical reference data (`backend/data/clinical-reference.json`)

```json
{
  "schemaVersion": 1,
  "sources": [{ "id": "<source-id>", "name": "<title>", "edition": "<edition>",
                "licenseStatus": "PERMISSION_GRANTED | OPEN_LICENSE", "licenseReference": "<permission ref>" }],
  "ingredients": [{
    "name": "<generic name>", "synonyms": ["<salt form / INN variant>"], "allergyGroups": ["<class>"],
    "maxDailyDose": { "amount": 0, "unit": "mg", "population": "<e.g. adults>", "citation": { "sourceId": "<source-id>", "page": "<page>" } },
    "renalCaution":   { "note": "<text>", "citation": { "sourceId": "<source-id>", "page": "<page>" } },
    "hepaticCaution": { "note": "<text>", "citation": { "sourceId": "<source-id>", "page": "<page>" } },
    "olderAdultCaution": { "note": "<text>", "minAge": 65, "citation": { "sourceId": "<source-id>", "page": "<page>" } },
    "adverseEffects": [{ "term": "<symptom>", "citation": { "sourceId": "<source-id>", "page": "<page>" } }],
    "verification": { "status": "VERIFIED", "reviewedBy": "<clinician>", "reviewedOn": "YYYY-MM-DD" }
  }],
  "interactions": [{ "ingredients": ["<a>", "<b>"], "severity": "MAJOR | MODERATE | MINOR",
                     "description": "<text>", "citation": { "sourceId": "<source-id>", "page": "<page>" },
                     "verification": { "status": "VERIFIED", "reviewedBy": "<clinician>", "reviewedOn": "YYYY-MM-DD" } }]
}
```

The file is validated at start-up (invalid content stops the server). Entries that are not
verified, lack a reviewer, or cite an unknown/unlicensed source are ignored or rejected. Tests use
`backend/tests/fakes/testClinicalReference.ts`, whose ingredient names and numbers are invented.

## Medicine RAG upgrade (agentic-ai)

- **Identification** (`app/rag/knowledge.py`): generic name, brand name, synonym and active
  ingredient, whole-word matching; a question naming several medicines, or a brand shared by
  several, gets a clarifying question instead of a guess.
- **Hybrid retrieval** (`app/rag/hybrid.py`): Gemini embeddings + pgvector cosine search fused
  with BM25 (Reciprocal Rank Fusion), filtered to the identified medicine, with a boost for the
  section the question asks about. A vector-search failure is reported, not papered over.
- **Citations**: every answer carries source name, edition, physical PDF page and verification
  status. The original eight curated entries are labelled "SathiAI curated plain-language
  summaries — not clinically verified". Their vectors are unchanged (no re-embedding needed).
- **Confidence** (`app/rag/evidence.py`): deterministic high/medium/low. Low → "I don't have that
  specific information", never a guess.
- **Source conflicts**: two sources stating different dose figures for the same section are
  reported explicitly ("Source A and Source B give different figures…").
- **Dosage** is only ever answered from a **verified** source.
- **Guardrails** (`app/agents/guardrails.py`) run before retrieval: emergency/overdose →
  escalation; "should I double up?" → never; "can I stop/change?" → ask the doctor;
  "is it safe?" → the assistant can't approve safety.
- New modes on `/agents/respond`: `medicine_information` (structured, cited sections — source text
  verbatim, unavailable sections marked) and `side_effect_lookup` (where reported symptoms appear
  in documented side effects). Both are deterministic catalog lookups.

## Official drug labels from openFDA (`python -m app.ingestion openfda`)

Because the NFI can't be stored without IPC's permission, the knowledge base is filled with public-domain
U.S. FDA drug labels from [openFDA](https://open.fda.gov/apis/drug/label/) (licence:
https://open.fda.gov/license/, CC0). Source manifest: `agentic-ai/data/sources/openfda-drug-labels.manifest.json`.

```bash
cd agentic-ai
python -m app.ingestion openfda                    # every medicine in data/sources/openfda-medicines.json
python -m app.ingestion openfda --only Warfarin    # refresh one; others are kept
python -m app.ingestion openfda --dry-run          # fetch and convert, write nothing
python -m app.rag                                  # embed the new text into Supabase pgvector (or restart agentic-ai)
```

How the importer works:

- **Which labels:** for each medicine, it takes the most recently updated label for an oral,
  single-ingredient product. Prescription labels come first, then over-the-counter "Drug Facts"
  labels (Paracetamol and Aspirin use OTC labels). Only generic names are sent to openFDA, never
  user data.
- **What it keeps:**
  - uses
  - forms and strengths
  - side effects
  - who should not take it
  - warnings, including the boxed warning
  - precautions, including "use in older adults"
  - interactions
  - overdose
  - storage

  Section numbers and cross-references are stripped. Each section is capped at 2,500 characters
  and marked as shortened.
- **Where it goes:** into `data/medicines/knowledge_base.json`, next to the curated summaries.
  Earlier openFDA entries are replaced, and other entries are untouched. Each entry's `source` says
  `verification_status: "unverified"` and gives the label date, the manufacturer and a DailyMed link.
- **What it never does:**
  - It never imports **dosage** text; the app shows dosage only from a verified source.
  - It never marks anything verified.
  - It never feeds the safety engine's numeric checks. Daily limits, interactions, and
    kidney/liver/age cautions still come only from clinician-verified `clinical-reference.json`.

How Medicine Safety uses the labels:

- **Medicine details screen:** shows the label sections with citations and the note "From a
  source that has not been clinically verified for this app".
- **Side-effect reports:** a reported symptom that appears in a label's side effects is shown as
  a *possible* association, naming the source as unverified. It is never presented as the cause.
- **Voice/chat medicine questions:** retrieve the label text through pgvector + BM25. Dosage
  questions are still refused unless a verified source exists.

Limits:

- These are US labels. Indian products can differ in strengths and excipients, and US brand names
  are not imported.
- Elders' Indian brand names (Glycomet, Crocin, Ecosprin…) match through the generic name or
  ingredients recorded for the medicine. In questions, about 40 common ones are also recognised by a
  fixed table (`app/agents/indian_brands.py`), which needs a pharmacist's review. Combined versions
  (Telma-H, Pan-D) are never treated as the plain brand.
- Medicines not in `openfda-medicines.json` have no label until they are added to that list.

## PDF ingestion with a licensing gate (`agentic-ai/app/ingestion`)

```bash
cd agentic-ai
python -m app.ingestion inspect <file.pdf> [--manifest data/sources/<id>.manifest.json]   # structure only, stores nothing
python -m app.ingestion extract <file.pdf|dataset.json> --manifest <manifest>              # licence gate -> data/processed/ (unverified)
python -m app.ingestion promote data/processed/<id>.extracted.json --manifest <manifest> --review <review.json>
```

- The gate fails closed: no manifest, `permission_pending`, `prohibited`, missing
  `retrieval_storage` use, a different file hash, or a copyright notice detected in the PDF itself
  without recorded written permission → refused, nothing written.
- `extract` parses NFI-style monographs (Indications, Dosage form, Dose, Contraindications,
  Precautions, Adverse effects, Drug interactions, Overdose, Storage, Schedule) with physical page
  numbers per field into **staging** (`data/processed/`, gitignored), all marked
  `unverified_extraction`. Missing fields stay missing.
- `promote` needs a clinician review file
  (`{"source_id", "reviewed_by", "reviewed_on", "approved": [names]}`); only approved entries are
  written to `data/medicines/verified/<source>.json`, which the RAG loads. Verification claims in
  input files are ignored.

### National Formulary of India, 6th edition

`agentic-ai/data/sources/nfi-6th-edition.manifest.json` records the NFI as
`permission_pending`. Its copyright page (PDF page 2) forbids storage in a retrieval system
without the prior written permission of the Indian Pharmacopoeia Commission, so **no NFI content
has been extracted, stored or embedded**. A structure-only inspection found 1001 pages, the
restriction notice, and ~549 monographs (field coverage: uses 545, dose 529, precautions 522,
contraindications 511, adverse effects 508, dosage forms 392, storage 35, inline interactions 14 —
NFI mostly cross-references Appendix 9 — overdose 1). Citations use physical PDF pages (e.g.
Metformin starts on page 533). The parser is imperfect (e.g. an indication heading can be picked up
as a monograph title), which is why every extraction requires review before promotion.

To use the NFI: obtain written permission from IPC, record it in the manifest
(`permission_granted`, reference, who confirmed it and when, `allowed_uses: ["retrieval_storage"]`),
run `extract`, have a clinician review and approve entries, then `promote`.

## Remaining clinical validation required before production

- Populate `clinical-reference.json` with clinician-verified, licensed data (limits by population,
  interactions, renal/hepatic/age guidance, adverse effects). Until then those checks are
  "not performed".
- Clinically review the emergency red-flag list and the escalation wording (Node
  `symptoms.ts`, Python `guardrails.py`), the symptom vocabulary (English + starter Hindi), and the
  monitoring thresholds.
- Salt forms / synonyms (e.g. "metformin hydrochloride") only match through verified `synonyms`.
- Units other than mg/g/mcg (ml, IU, drops) are compared only when identical.
- Brand → generic mapping is limited to what the knowledge base contains; elders should record the
  generic name / composition from the strip.
- Obtain IPC permission before any NFI content is used, and review every promoted entry.
- Have a clinician review the imported openFDA label text, and decide whether US labelling is acceptable for
  Indian users. A clinician can cite openFDA labels when adding verified entries to `clinical-reference.json`.
