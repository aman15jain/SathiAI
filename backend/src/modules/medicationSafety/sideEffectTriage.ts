import { containsWord, normalizeSubstance } from './normalize';
import type { EmergencyAssessment } from './symptoms';
import { EMERGENCY_INSTRUCTIONS, symptomLabel } from './symptoms';
import type { SafetyDose, SafetyMedicine } from './safetyRules';

/**
 * Deterministic escalation for a reported possible side effect. Pure: no I/O, no clock of its own,
 * no AI. The emergency decision is made by `detectEmergency` BEFORE this runs and is never
 * downgraded here; nothing a model says can change the category.
 *
 *   URGENT_EMERGENCY      red-flag symptom or possible overdose -> emergency instructions + SOS screen
 *   PROMPT_MEDICAL_REVIEW contact the treating doctor/pharmacist today
 *   NON_URGENT_FOLLOW_UP  monitor, record, and mention it to the doctor/pharmacist
 *
 * Over-escalating is the safe failure mode: anything the rules can't classify goes UP a level,
 * never down. The rule set and wording are a SathiAI protocol that has NOT yet been reviewed by a
 * clinician (`ESCALATION_PROTOCOL.reviewStatus`) — see docs/medication-safety.md.
 */

export type EscalationCategory = 'URGENT_EMERGENCY' | 'PROMPT_MEDICAL_REVIEW' | 'NON_URGENT_FOLLOW_UP';
export type GuidanceLanguage = 'en' | 'hi' | 'hinglish';

export const ESCALATION_PROTOCOL = {
  id: 'sathi-side-effect-escalation',
  version: '1.0',
  reviewStatus: 'PENDING_CLINICAL_REVIEW' as const,
};

/** Symptoms that by themselves call for a prompt professional review (older adults; the reasons
 * are stated to the caregiver). Red-flag versions of these are emergencies and never reach here. */
const PROMPT_SYMPTOMS: Record<string, string> = {
  allergic_reaction: 'a possible allergic reaction',
  rash: 'a rash or itching, which can be an allergic reaction',
  bruising: 'bruising or bleeding',
  palpitations: 'a fast or pounding heartbeat',
  swelling: 'new swelling of the ankles or feet',
  low_sugar_signs: 'shakiness or sweating, which can be a sign of low blood sugar',
  vomiting: 'vomiting, which can stop medicines being kept down',
  dizziness: 'dizziness, which raises the risk of a fall in older adults',
};

/** Same symptom reported again within this window -> prompt review (it is persisting/recurring). */
export const RECURRENCE_WINDOW_DAYS = 7;
const DAY_MS = 86_400_000;

export interface TriageReason {
  code: 'RED_FLAG' | 'PROMPT_SYMPTOM' | 'ALLERGY_MATCH' | 'RECURRING_SYMPTOM' | 'UNRECOGNISED_SYMPTOM' | 'OPEN_DOSE_CONCERN' | 'ROUTINE_SYMPTOM';
  detail: string;
}

export interface TriageResult {
  category: EscalationCategory;
  reasons: TriageReason[];
  protocol: typeof ESCALATION_PROTOCOL;
}

export interface TriageInput {
  emergency: EmergencyAssessment;
  symptoms: string[];
  medicines: SafetyMedicine[];
  allergies: { substance: string; normalizedSubstance: string }[];
  /** Earlier reports (not including this one). */
  previousReports: { createdAt: Date; matchedSymptoms: string[] }[];
  /** Open dose-related concerns from the deterministic engine (overdose / excess doses). */
  openDoseConcernTitles: string[];
  now: Date;
}

/** Recorded allergies that match an ingredient (or the name) of an active medicine. */
export function allergyMatches(medicines: SafetyMedicine[], allergies: TriageInput['allergies']): { medicineId: string; medicineName: string; allergy: string }[] {
  const out: { medicineId: string; medicineName: string; allergy: string }[] = [];
  for (const m of medicines) {
    const names = [m.name, m.genericName, ...m.ingredients.map((i) => i.normalizedName || i.name)].filter((n): n is string => !!n).map(normalizeSubstance);
    for (const a of allergies) {
      const allergy = a.normalizedSubstance || normalizeSubstance(a.substance);
      if (allergy && names.some((n) => n === allergy || containsWord(n, allergy))) {
        out.push({ medicineId: m.id, medicineName: m.name, allergy: a.substance });
      }
    }
  }
  return out;
}

export function triageSideEffect(input: TriageInput): TriageResult {
  const protocol = ESCALATION_PROTOCOL;
  if (input.emergency.isEmergency) {
    return {
      category: 'URGENT_EMERGENCY',
      reasons: input.emergency.matched.map((m) => ({ code: 'RED_FLAG', detail: `Red-flag symptom reported: ${m.label}.` })),
      protocol,
    };
  }

  const reasons: TriageReason[] = [];
  for (const s of input.symptoms) {
    if (PROMPT_SYMPTOMS[s]) reasons.push({ code: 'PROMPT_SYMPTOM', detail: `Reported ${PROMPT_SYMPTOMS[s]}.` });
  }
  const allergyHits = allergyMatches(input.medicines, input.allergies);
  for (const hit of allergyHits) {
    reasons.push({ code: 'ALLERGY_MATCH', detail: `A recorded allergy (${hit.allergy}) matches the medicine ${hit.medicineName}.` });
  }
  const since = input.now.getTime() - RECURRENCE_WINDOW_DAYS * DAY_MS;
  for (const s of input.symptoms) {
    const earlier = input.previousReports.filter((r) => r.createdAt.getTime() >= since && r.matchedSymptoms.includes(s)).length;
    if (earlier > 0) {
      reasons.push({ code: 'RECURRING_SYMPTOM', detail: `${symptomLabel(s)} was also reported ${earlier} time${earlier === 1 ? '' : 's'} in the last ${RECURRENCE_WINDOW_DAYS} days.` });
    }
  }
  for (const title of input.openDoseConcernTitles) {
    reasons.push({ code: 'OPEN_DOSE_CONCERN', detail: `There is an unresolved dose concern: ${title}.` });
  }
  if (input.symptoms.length === 0) {
    reasons.push({ code: 'UNRECOGNISED_SYMPTOM', detail: 'The symptom could not be recognised automatically, so a person should review it.' });
  }

  if (reasons.length) return { category: 'PROMPT_MEDICAL_REVIEW', reasons, protocol };
  return {
    category: 'NON_URGENT_FOLLOW_UP',
    reasons: [{ code: 'ROUTINE_SYMPTOM', detail: `Reported ${input.symptoms.map(symptomLabel).join(', ')}; no red flags or other escalation rules matched.` }],
    protocol,
  };
}

// ---------------------------------------------------------------------------------------------
// Fixed wording. Every reply states what to do next and when to get immediate help; none says the
// medicine caused the symptom, none suggests stopping/starting/changing a medicine, and none gives
// a home remedy or treatment.
// ---------------------------------------------------------------------------------------------

export function guidanceLanguage(language: string | null | undefined): GuidanceLanguage {
  return language === 'hi' ? 'hi' : language === 'hinglish' ? 'hinglish' : 'en';
}

export const CATEGORY_LABELS: Record<EscalationCategory, Record<GuidanceLanguage, string>> = {
  URGENT_EMERGENCY: { en: 'Urgent: possible emergency', hi: 'तुरंत: संभावित आपात स्थिति', hinglish: 'Urgent: emergency ho sakti hai' },
  PROMPT_MEDICAL_REVIEW: { en: 'Contact the doctor or pharmacist today', hi: 'आज ही डॉक्टर या फार्मासिस्ट से बात करें', hinglish: 'Aaj hi doctor ya pharmacist se baat karein' },
  NON_URGENT_FOLLOW_UP: { en: 'Monitor and mention it to the doctor', hi: 'ध्यान रखें और डॉक्टर को बताएँ', hinglish: 'Dhyan rakhein aur doctor ko batayein' },
};

const SYMPTOM_LABELS: Record<string, { hi: string; hinglish: string }> = {
  nausea: { hi: 'जी मिचलाना', hinglish: 'ji machlana' },
  vomiting: { hi: 'उल्टी', hinglish: 'ulti' },
  diarrhoea: { hi: 'दस्त', hinglish: 'dast' },
  constipation: { hi: 'कब्ज', hinglish: 'kabz' },
  stomach_pain: { hi: 'पेट दर्द', hinglish: 'pet dard' },
  dizziness: { hi: 'चक्कर', hinglish: 'chakkar' },
  headache: { hi: 'सिर दर्द', hinglish: 'sar dard' },
  fatigue: { hi: 'थकान या कमजोरी', hinglish: 'thakaan ya kamzori' },
  drowsiness: { hi: 'नींद या सुस्ती', hinglish: 'neend ya susti' },
  insomnia: { hi: 'नींद न आना', hinglish: 'neend na aana' },
  rash: { hi: 'दाने या खुजली', hinglish: 'daane ya khujli' },
  allergic_reaction: { hi: 'संभावित एलर्जी', hinglish: 'allergy ho sakti hai' },
  cough: { hi: 'खांसी', hinglish: 'khansi' },
  muscle_pain: { hi: 'मांसपेशियों में दर्द', hinglish: 'muscle mein dard' },
  swelling: { hi: 'टखनों या पैरों में सूजन', hinglish: 'pairon mein sujan' },
  palpitations: { hi: 'तेज़ धड़कन', hinglish: 'tez dhadkan' },
  bruising: { hi: 'नील पड़ना या खून आना', hinglish: 'neel padna ya khoon aana' },
  dry_mouth: { hi: 'मुँह सूखना', hinglish: 'munh sookhna' },
  metallic_taste: { hi: 'मुँह में धातु जैसा स्वाद', hinglish: 'munh mein metal jaisa swaad' },
  loss_of_appetite: { hi: 'भूख न लगना', hinglish: 'bhookh na lagna' },
  low_sugar_signs: { hi: 'कंपकंपी या पसीना', hinglish: 'kaanpna ya paseena' },
};

export function localizedSymptom(id: string, language: GuidanceLanguage): string {
  if (language === 'en') return symptomLabel(id);
  return SYMPTOM_LABELS[id]?.[language] ?? symptomLabel(id);
}

function list(items: string[], language: GuidanceLanguage): string {
  if (items.length <= 1) return items[0] ?? '';
  const and = language === 'en' ? 'and' : language === 'hi' ? 'और' : 'aur';
  return `${items.slice(0, -1).join(', ')} ${and} ${items[items.length - 1]}`;
}

const GET_HELP_NOW: Record<GuidanceLanguage, string> = {
  en: 'Call 112 straight away (or 108 for an ambulance) and press SOS if you get chest pain, trouble breathing, swelling of the face, lips or tongue, fainting, a fit, or you feel much worse.',
  hi: 'अगर सीने में दर्द, सांस लेने में तकलीफ़, चेहरे, होंठ या जीभ में सूजन, बेहोशी या दौरा हो, या तबीयत बहुत बिगड़े, तो तुरंत 112 (या एम्बुलेंस के लिए 108) पर कॉल करें और SOS दबाएँ।',
  hinglish: 'Agar seene mein dard, saans lene mein dikkat, chehre, honth ya jeebh mein sujan, behoshi ya daura ho, ya tabiyat bahut bigde, to turant 112 (ya ambulance ke liye 108) par call karein aur SOS dabayein.',
};

const DO_NOT_CHANGE: Record<GuidanceLanguage, string> = {
  en: "Don't stop, skip or change any medicine on your own.",
  hi: 'कोई भी दवा अपने आप बंद, छोड़ें या बदलें नहीं।',
  hinglish: 'Koi bhi dawai apne aap band, skip ya change na karein.',
};

const ELDER_NEXT_STEP: Record<Exclude<EscalationCategory, 'URGENT_EMERGENCY'>, Record<GuidanceLanguage, string>> = {
  PROMPT_MEDICAL_REVIEW: {
    en: 'Please contact your doctor or pharmacist today about this, and tell them which medicines you take.',
    hi: 'कृपया आज ही अपने डॉक्टर या फार्मासिस्ट से इस बारे में बात करें और उन्हें बताएँ कि आप कौन-सी दवाइयाँ लेते हैं।',
    hinglish: 'Please aaj hi apne doctor ya pharmacist se iske baare mein baat karein, aur unhe batayein ki aap kaun-si dawaiyan lete hain.',
  },
  NON_URGENT_FOLLOW_UP: {
    en: 'Please note when it started, how long it lasts and what you were doing, and tell your doctor or pharmacist about it. Tell them sooner if it does not go away or gets worse.',
    hi: 'कृपया लिख लें कि यह कब शुरू हुआ, कितनी देर रहा और आप उस समय क्या कर रहे थे, और अपने डॉक्टर या फार्मासिस्ट को बताएँ। अगर यह ठीक न हो या बढ़ जाए तो जल्दी बताएँ।',
    hinglish: 'Please note kar lein ki yeh kab shuru hua, kitni der raha aur aap us waqt kya kar rahe the, aur apne doctor ya pharmacist ko batayein. Agar theek na ho ya badh jaaye to jaldi batayein.',
  },
};

const RECORDED: Record<GuidanceLanguage, (symptoms: string) => string> = {
  en: (s) => `Thank you for telling me. I've recorded ${s || 'how you feel'} and let your family know.`,
  hi: (s) => `बताने के लिए धन्यवाद। मैंने ${s || 'आपकी तकलीफ़'} दर्ज कर ली है और आपके परिवार को बता दिया है।`,
  hinglish: (s) => `Batane ke liye shukriya. Maine ${s || 'aapki takleef'} record kar li hai aur aapke parivaar ko bata diya hai.`,
};

const EMERGENCY_TEXT: Record<GuidanceLanguage, string> = {
  en: EMERGENCY_INSTRUCTIONS,
  hi: 'यह आपात स्थिति हो सकती है। अभी 112 पर कॉल करें (या एम्बुलेंस के लिए 108), या नज़दीकी अस्पताल जाएँ। परिवार को बताने के लिए SOS बटन दबाएँ। अगर ज़्यादा दवा ली गई हो, तो और न लें, और दवा की पट्टी या बोतल डॉक्टर को दिखाने के लिए साथ रखें।',
  hinglish: 'Yeh emergency ho sakti hai. Abhi 112 par call karein (ya ambulance ke liye 108), ya nazdeeki hospital jaayein. Parivaar ko batane ke liye SOS button dabayein. Agar zyada dawai le li ho, to aur na lein, aur dawai ki strip ya bottle doctor ko dikhane ke liye saath rakhein.',
};

export interface EvidenceMention {
  symptomId: string;
  medicineName: string;
  sourceName: string;
}

/** "X is listed among possible side effects in <source> for <medicine>. This doesn't mean ..." */
function evidenceSentence(mentions: EvidenceMention[], language: GuidanceLanguage): string | null {
  if (mentions.length === 0) return null;
  const first = mentions[0]!;
  const symptom = localizedSymptom(first.symptomId, language);
  const more = mentions.length > 1;
  if (language === 'hi') {
    return `${first.sourceName} में ${first.medicineName} के संभावित दुष्प्रभावों में ${symptom} लिखा है${more ? ' (और भी मिलान मिले हैं)' : ''}। इसका मतलब यह नहीं कि यह दवा ही इसकी वजह है।`;
  }
  if (language === 'hinglish') {
    return `${first.sourceName} mein ${first.medicineName} ke possible side effects mein ${symptom} likha hai${more ? ' (aur matches bhi mile hain)' : ''}. Iska matlab yeh nahi ki yahi dawai iski wajah hai.`;
  }
  const label = symptomLabel(first.symptomId);
  return `${label.charAt(0).toUpperCase()}${label.slice(1)} is listed among the possible side effects of ${first.medicineName} in the ${first.sourceName}${more ? ' (there are other matches too)' : ''}. That does not mean this medicine caused it.`;
}

/** What the elder sees and hears. */
export function elderGuidance(triage: TriageResult, symptoms: string[], mentions: EvidenceMention[], language: GuidanceLanguage): { message: string; steps: string[]; whenToGetHelp: string } {
  if (triage.category === 'URGENT_EMERGENCY') {
    return { message: EMERGENCY_TEXT[language], steps: [EMERGENCY_TEXT[language]], whenToGetHelp: GET_HELP_NOW[language] };
  }
  const recorded = RECORDED[language](list(symptoms.map((s) => localizedSymptom(s, language)), language));
  const next = ELDER_NEXT_STEP[triage.category][language];
  const evidence = evidenceSentence(mentions, language);
  const steps = [next, DO_NOT_CHANGE[language]];
  const message = [recorded, evidence, next, DO_NOT_CHANGE[language], GET_HELP_NOW[language]].filter(Boolean).join(' ');
  return { message, steps, whenToGetHelp: GET_HELP_NOW[language] };
}

/** Next steps for a linked caregiver (English, the language of caregiver notifications). Help the
 * elder reach their own clinician; never change the prescription. */
export function caregiverNextSteps(category: EscalationCategory): { nextSteps: string[]; whenToGetHelp: string[] } {
  const whenToGetHelp = [
    'Call 112 (or 108 for an ambulance) at once for chest pain, trouble breathing, swelling of the face, lips or tongue, fainting, a fit, signs of a stroke, vomiting blood or black stools, or if too much medicine may have been taken.',
    'Contact the treating doctor or pharmacist the same day if the symptom is getting worse, keeps coming back, or worries you or the elder.',
  ];
  if (category === 'URGENT_EMERGENCY') {
    return {
      nextSteps: [
        'Check on the elder now, or ask someone nearby to — emergency instructions were shown to them.',
        'Make sure emergency services (112 / 108) have been called if the elder has not already done so.',
        'Keep the medicine strips or bottles to show the doctor, and do not give any more doses until a doctor has advised.',
      ],
      whenToGetHelp,
    };
  }
  if (category === 'PROMPT_MEDICAL_REVIEW') {
    return {
      nextSteps: [
        'Help the elder contact their doctor or pharmacist today about this symptom.',
        'Share the medicine list and the recent dose history below with the doctor or pharmacist.',
        'Do not stop, start or change any medicine unless the doctor or pharmacist advises it.',
      ],
      whenToGetHelp,
    };
  }
  return {
    nextSteps: [
      'Check in with the elder about how they feel.',
      'Note when the symptom started, how long it lasts and whether it comes back, and mention it to the doctor or pharmacist.',
      'Do not stop, start or change any medicine unless the doctor or pharmacist advises it.',
    ],
    whenToGetHelp,
  };
}

/** 7-day dose facts per medicine for the caregiver brief (confirmed doses only count as taken). */
export function doseFacts(medicines: SafetyMedicine[], doses: SafetyDose[], now: Date, days = 7) {
  const since = now.getTime() - days * DAY_MS;
  return medicines.map((m) => {
    const mine = doses.filter((d) => d.medicineId === m.id && d.scheduledFor.getTime() >= since && d.scheduledFor.getTime() <= now.getTime());
    const lastTaken = mine
      .filter((d) => d.status === 'TAKEN' && d.respondedAt)
      .sort((a, b) => b.respondedAt!.getTime() - a.respondedAt!.getTime())[0];
    return {
      medicineId: m.id,
      name: m.name,
      ingredients: m.ingredients.map((i) => i.name),
      prescribed: m.prescription
        ? { timesPerDay: m.prescription.timesPerDay, unitsPerDose: m.prescription.unitsPerDose, maxUnitsPerDay: m.prescription.maxUnitsPerDay }
        : null,
      windowDays: days,
      taken: mine.filter((d) => d.status === 'TAKEN').length,
      skipped: mine.filter((d) => d.status === 'SKIPPED').length,
      missed: mine.filter((d) => d.status === 'MISSED').length,
      lastTakenAt: lastTaken?.respondedAt?.toISOString() ?? null,
    };
  });
}
