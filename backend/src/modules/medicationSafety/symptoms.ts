import type { ClinicalReference, ResolvedCitation } from './clinicalReference';
import { containsWord, normalizeSubstance } from './normalize';
import type { SafetyDose, SafetyMedicine } from './safetyRules';

/**
 * Side-effect report handling: deterministic keyword matching only.
 *
 * 1. `detectEmergency` runs FIRST and synchronously, before anything else touches the report —
 *    a possible overdose or a red-flag symptom immediately returns escalation instructions and
 *    never waits for retrieval, the AI service or anything else.
 * 2. `extractSymptoms` maps the free text onto a small symptom vocabulary.
 * 3. `associateSymptoms` lists *possible* associations (documented adverse effect in verified
 *    reference data, or a recent confirmed dose). It never claims the medicine caused anything.
 *
 * The red-flag list is deliberately broad (over-escalating is the safe failure mode) and must be
 * reviewed by a clinician before production use — see docs/medication-safety.md.
 */

export const EMERGENCY_INSTRUCTIONS =
  'This could be a medical emergency. Call 112 now (or 108 for an ambulance), or go to the nearest hospital. ' +
  'Press the SOS button to alert your family. If too much medicine may have been taken, do not take any more, ' +
  'and keep the medicine strips or bottles to show the doctor.';

export const ASSOCIATION_CAVEAT =
  'These are possible links only — they do not mean the medicine caused the symptom. ' +
  "Don't stop or change any medicine on your own; tell your doctor or pharmacist about the symptom.";

interface RedFlag {
  id: string;
  label: string;
  pattern: RegExp;
}

const RED_FLAGS: RedFlag[] = [
  { id: 'possible_overdose', label: 'possible overdose', pattern: /\b(overdose|over dose|too many (tablets|pills|medicines?|capsules)|(took|taken|swallowed) (too much|too many|(an? )?extra|(a )?double( dose)?|two doses|2 doses|the whole (strip|bottle))|swallowed (too many|extra)|(took|taken|had|swallowed) (my |the )?(\w+ )?(tablets?|pills?|medicines?|medication|dose|capsules?) twice|(took|taken) (it|them) twice|accidentally (took|taken|swallowed))\b|\b(do baar (dawai|dawa|dose|goli)|double dose le li|zyada dawai (le li|kha li)|galti se (do|zyada|extra))\b|दो बार दवा|दो बार खुराक|ज़्यादा दवा|ज्यादा दवा|गलती से (दो|ज़्यादा|ज्यादा)/i },
  { id: 'chest_pain', label: 'chest pain', pattern: /\b(chest pain|pain in (my|the) chest|chest (tightness|pressure)|heart attack)\b|\b(seene|chhati|chhaati) (mein|me) dard\b|सीने में दर्द|छाती में दर्द/i },
  { id: 'breathing', label: 'difficulty breathing', pattern: /\b(can'?t breathe|cannot breathe|difficulty breathing|trouble breathing|short(ness)? of breath|breathless|choking|wheezing badly|asthma attack|asthma ka (attack|daura))\b|\bsaans (nahi|nahin|lene mein (dikkat|takleef)|phool)|सांस (नहीं|लेने में)|(अस्थमा|दमा|asthma).{0,6}(अटैक|attack)/i },
  { id: 'anaphylaxis', label: 'swelling of face, lips, tongue or throat', pattern: /\b(swollen|swelling( of)?|swelled)\b.{0,20}\b(face|lips?|tongue|throat|mouth)\b|\b(face|lips?|tongue|throat)\b.{0,15}\b(swollen|swelling|swelled)\b|throat (is )?closing/i },
  { id: 'collapse', label: 'fainting or unconsciousness', pattern: /\b(fainted|fainting|passed out|unconscious|collapsed?|can'?t wake|not waking|blacked out|behosh)\b|बेहोश/i },
  { id: 'seizure', label: 'seizure', pattern: /\b(seizures?|having (a )?fits?|fits|convulsions?|convulsing|daura pad)\b|दौरा/i },
  { id: 'stroke_signs', label: 'possible stroke signs', pattern: /\b(slurred speech|face (is )?drooping|can'?t move (my )?(arm|leg|side)|weakness on one side|sudden confusion|numb(ness)? on one side)\b/i },
  { id: 'bleeding', label: 'serious bleeding', pattern: /\b(vomiting blood|blood in (vomit|stool|urine)|black (tarry )?stools?|coughing (up )?blood|bleeding (a lot|heavily|won'?t stop|that won'?t stop)|heavy bleeding)\b|खून की उल्टी/i },
  { id: 'severe_rash', label: 'severe skin reaction', pattern: /\b(blisters?|peeling skin|skin (is )?peeling|rash with fever)\b/i },
  { id: 'very_low_sugar', label: 'possible very low blood sugar', pattern: /\b(sugar (is )?very low|very low sugar|hypo(glycaemia|glycemia)?|shaking and sweating|confused and sweating)\b/i },
];

interface SymptomTerm {
  id: string;
  label: string;
  /** Words/phrases that mean this symptom (English + a small Hindi starter set). */
  synonyms: string[];
}

export const SYMPTOM_VOCABULARY: SymptomTerm[] = [
  { id: 'nausea', label: 'nausea', synonyms: ['nausea', 'nauseous', 'feel sick', 'feeling sick', 'queasy', 'जी मिचला', 'ji machla', 'ji mitla', 'ji machal'] },
  { id: 'vomiting', label: 'vomiting', synonyms: ['vomit', 'vomiting', 'vomited', 'throwing up', 'threw up', 'उल्टी', 'ulti', 'ultee'] },
  { id: 'diarrhoea', label: 'diarrhoea', synonyms: ['diarrhoea', 'diarrhea', 'loose motion', 'loose motions', 'loose stools', 'दस्त', 'dast'] },
  { id: 'constipation', label: 'constipation', synonyms: ['constipation', 'constipated', 'कब्ज', 'kabz'] },
  { id: 'stomach_pain', label: 'stomach pain', synonyms: ['stomach pain', 'stomach ache', 'stomachache', 'abdominal pain', 'tummy ache', 'stomach upset', 'upset stomach', 'पेट दर्द', 'पेट में दर्द', 'pet dard', 'pet mein dard'] },
  { id: 'dizziness', label: 'dizziness', synonyms: ['dizzy', 'dizziness', 'light headed', 'lightheaded', 'giddy', 'giddiness', 'चक्कर', 'chakkar', 'sar ghoom'] },
  { id: 'headache', label: 'headache', synonyms: ['headache', 'head ache', 'head is paining', 'सिर दर्द', 'सिरदर्द', 'sar dard', 'sir dard', 'sardard'] },
  { id: 'fatigue', label: 'tiredness', synonyms: ['tired', 'tiredness', 'fatigue', 'weakness', 'weak', 'no energy', 'कमजोरी', 'कमज़ोरी', 'थकान', 'kamzori', 'thakaan', 'thakan'] },
  { id: 'drowsiness', label: 'drowsiness', synonyms: ['drowsy', 'drowsiness', 'sleepy', 'sleepiness', 'नींद'] },
  { id: 'insomnia', label: 'trouble sleeping', synonyms: ['trouble sleeping', "can't sleep", 'cannot sleep', 'insomnia', 'sleepless'] },
  { id: 'rash', label: 'rash or itching', synonyms: ['rash', 'rashes', 'itching', 'itchy', 'hives', 'skin allergy', 'खुजली', 'दाने', 'khujli', 'daane', 'chakatte'] },
  { id: 'allergic_reaction', label: 'possible allergic reaction', synonyms: ['allergic reaction', 'allergic', 'allergy', 'एलर्जी', 'allergy ho gayi'] },
  { id: 'cough', label: 'cough', synonyms: ['cough', 'coughing', 'dry cough', 'खांसी', 'khansi'] },
  { id: 'muscle_pain', label: 'muscle pain', synonyms: ['muscle pain', 'muscle ache', 'muscle aches', 'body ache', 'body pain', 'joint pain', 'cramps'] },
  { id: 'swelling', label: 'swelling of ankles or feet', synonyms: ['swollen ankles', 'swollen feet', 'ankle swelling', 'feet swelling', 'swelling in legs', 'पैरों में सूजन', 'pairon mein sujan', 'pair suj'] },
  { id: 'palpitations', label: 'fast or pounding heartbeat', synonyms: ['palpitations', 'heart racing', 'racing heart', 'heart pounding', 'fast heartbeat', 'धड़कन तेज', 'घबराहट', 'ghabrahat', 'dhadkan tez'] },
  { id: 'bruising', label: 'bruising or bleeding', synonyms: ['bruise', 'bruises', 'bruising', 'bleeding gums', 'nose bleed', 'nosebleed'] },
  { id: 'dry_mouth', label: 'dry mouth', synonyms: ['dry mouth', 'mouth is dry'] },
  { id: 'metallic_taste', label: 'metallic taste', synonyms: ['metallic taste', 'metal taste', 'strange taste'] },
  { id: 'loss_of_appetite', label: 'loss of appetite', synonyms: ['no appetite', 'loss of appetite', 'not hungry', 'भूख नहीं', 'bhookh nahi', 'bhook nahi'] },
  { id: 'low_sugar_signs', label: 'shakiness or sweating', synonyms: ['shaky', 'shaking', 'sweating', 'sweaty', 'trembling'] },
];

export interface EmergencyAssessment {
  isEmergency: boolean;
  matched: { id: string; label: string }[];
  instructions: string | null;
}

/** Pure and synchronous on purpose: nothing may delay emergency escalation. */
export function detectEmergency(text: string): EmergencyAssessment {
  const matched = RED_FLAGS.filter((f) => f.pattern.test(text)).map(({ id, label }) => ({ id, label }));
  return { isEmergency: matched.length > 0, matched, instructions: matched.length ? EMERGENCY_INSTRUCTIONS : null };
}

function phraseIn(text: string, phrase: string): boolean {
  // Devanagari has no reliable \b; plain substring matching is used for it.
  if (/[ऀ-ॿ]/.test(phrase)) return text.includes(phrase);
  return containsWord(text, phrase);
}

/** Symptom ids mentioned in `text`, in vocabulary order. */
export function extractSymptoms(text: string): string[] {
  return SYMPTOM_VOCABULARY.filter((s) => s.synonyms.some((syn) => phraseIn(text, syn))).map((s) => s.id);
}

const QUESTION_START = /^\s*(what|which|why|how|can|could|should|is|are|does|do|will|tell me|kya|kaun|kyun|kaise)\b/i;
const REPORT_PHRASE =
  /\b(i('m| am)? (having|getting|got) (a |some )?side effects?|i think (i have|i'm having) (a |an )?(side effects?|allergic reaction)|i (feel|am feeling|'m feeling|felt) (sick|dizzy|unwell|weak|nauseous|drowsy|tired|giddy|itchy)|i (have|got|'ve got|am having|'m having) (a |an )?(rash|headache|stomach ?ache|stomach pain|upset stomach|diarrh(o)?ea|loose motions?|itching|cough|body ache|allergic reaction|swelling|hives)|(feeling|felt) (dizzy|sick|nauseous|unwell) after|after (taking )?(my|the) (medicine|medication|tablets?|pills?))\b|\b(ho raha|ho rahi|ho rahe|lag raha|lag rahi|aa raha|aa rahe)\b/i;

/** True when free text reads as a report of feeling unwell (not a question about a medicine).
 * Red flags are checked separately (and first) by `detectEmergency`. */
export function isSideEffectStatement(text: string): boolean {
  if (QUESTION_START.test(text) || text.trim().endsWith('?')) return false;
  return extractSymptoms(text).length > 0 && (REPORT_PHRASE.test(text) || /[ऀ-ॿ]/.test(text));
}

export function symptomLabel(id: string): string {
  return SYMPTOM_VOCABULARY.find((s) => s.id === id)?.label ?? id;
}

export function symptomSynonyms(id: string): string[] {
  return SYMPTOM_VOCABULARY.find((s) => s.id === id)?.synonyms ?? [id];
}

export type AssociationBasis = 'VERIFIED_DOCUMENTED_ADVERSE_EFFECT' | 'KNOWLEDGE_BASE_SIDE_EFFECT' | 'RECENT_CONFIRMED_DOSE';

export interface SymptomAssociation {
  medicineId: string;
  medicineName: string;
  symptom: string;
  basis: AssociationBasis;
  detail: string;
  /** "VERIFIED" only for clinician-verified reference data. */
  verification: 'VERIFIED' | 'UNVERIFIED' | 'NOT_APPLICABLE';
  citations: ResolvedCitation[];
}

const RECENT_DOSE_HOURS = 24;

/**
 * Possible associations from deterministic sources only:
 *  - a verified reference entry lists the symptom as an adverse effect of an ingredient, and
 *  - a dose of the medicine was confirmed as taken in the 24 hours before the report.
 * Knowledge-base (RAG) matches are added by the service separately and labelled unverified.
 */
export function associateSymptoms(input: {
  symptoms: string[];
  medicines: SafetyMedicine[];
  doses: SafetyDose[];
  reference: ClinicalReference;
  now: Date;
}): SymptomAssociation[] {
  const out: SymptomAssociation[] = [];
  for (const m of input.medicines) {
    for (const symptom of input.symptoms) {
      const synonyms = symptomSynonyms(symptom).map(normalizeSubstance);
      for (const ingredient of m.ingredients) {
        const ref = input.reference.ingredient(ingredient.normalizedName || ingredient.name);
        const documented = ref?.adverseEffects.find((a) => synonyms.some((s) => containsWord(a.term, s) || containsWord(s, a.term)));
        if (documented) {
          out.push({
            medicineId: m.id,
            medicineName: m.name,
            symptom: symptomLabel(symptom),
            basis: 'VERIFIED_DOCUMENTED_ADVERSE_EFFECT',
            detail: `${symptomLabel(symptom)} is listed as a possible side effect of ${ingredient.name} in the verified reference.`,
            verification: 'VERIFIED',
            citations: [input.reference.resolve(documented.citation)],
          });
        }
      }
    }

    const lastTaken = input.doses
      .filter((d) => d.medicineId === m.id && d.status === 'TAKEN' && d.respondedAt && input.now.getTime() - d.respondedAt.getTime() <= RECENT_DOSE_HOURS * 3_600_000 && d.respondedAt.getTime() <= input.now.getTime())
      .sort((a, b) => b.respondedAt!.getTime() - a.respondedAt!.getTime())[0];
    if (lastTaken && input.symptoms.length) {
      const hours = Math.max(0, Math.round((input.now.getTime() - lastTaken.respondedAt!.getTime()) / 3_600_000));
      out.push({
        medicineId: m.id,
        medicineName: m.name,
        symptom: input.symptoms.map(symptomLabel).join(', '),
        basis: 'RECENT_CONFIRMED_DOSE',
        detail: `A dose of ${m.name} was confirmed as taken about ${hours} hour${hours === 1 ? '' : 's'} before this report. Timing alone does not show the medicine caused it.`,
        verification: 'NOT_APPLICABLE',
        citations: [],
      });
    }
  }
  return out;
}
