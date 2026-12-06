/**
 * Phase 16: the deterministic voice command router. Pure functions only — no I/O, no LLM. It turns
 * one utterance (English, Hindi in Devanagari, or Hinglish in Latin script) into a structured
 * command; VoiceAssistantService decides what is allowed and executes it.
 *
 * Order matters: specific commands are matched before the broad ones they could be swallowed by
 * (a message that *says* "I need help" is a message, not an SOS; "call my emergency contact" is a
 * call, not an emergency).
 */

export type CommandCategory =
  | 'MEDICINE_QUERY'
  | 'MEDICINE_STATUS'
  | 'DOSE_ACTION'
  | 'REMINDER_MANAGEMENT'
  | 'HEALTH_QUERY'
  | 'WEARABLE_QUERY'
  | 'ACTIVITY_QUERY'
  | 'GAME_CONTROL'
  | 'CAREGIVER_QUERY'
  | 'BOOKING_QUERY'
  | 'NAVIGATION'
  | 'EMERGENCY_SOS'
  | 'CALL_CONTACT'
  | 'COMMUNICATION'
  | 'PROFILE_SETTINGS'
  | 'SIDE_EFFECT_REPORT'
  | 'CONVERSATION_CONTROL'
  | 'GENERAL_QUESTION'
  | 'UNKNOWN';

export type SpeechStyle = 'en' | 'hi' | 'hinglish';
export type WearableMetric = 'STEPS' | 'SLEEP' | 'HEART_RATE';
/** Readings kept in the Health Tracker. */
export type VitalKind = 'BLOOD_PRESSURE' | 'BLOOD_GLUCOSE' | 'BODY_TEMPERATURE' | 'BLOOD_OXYGEN';
export type DayRef = 'TODAY' | 'YESTERDAY' | 'WEEK';
export type GameKey = 'MEMORY_MATCH' | 'PATTERN_RECOGNITION' | 'ATTENTION_EXERCISE' | 'SEQUENCE_RECALL';

export interface Command {
  category: CommandCategory;
  /** The specific operation within the category, e.g. 'TAKEN', 'OPEN', 'SEND_MESSAGE'. */
  name?: string;
  /** A person ("my daughter", "Priya") or medicine named in the utterance. */
  target?: string;
  /** Message text for SEND_MESSAGE. */
  body?: string;
  screen?: string;
  metric?: WearableMetric;
  vital?: VitalKind;
  day?: DayRef;
  /** The user asked to see something (open the screen) as well as hear it. */
  show?: boolean;
  game?: GameKey;
  language?: 'en' | 'hi';
  media?: 'AUDIO' | 'VIDEO';
}

export interface Utterance {
  /** Wake word removed, case and punctuation kept — used where the user's own words are reused (messages). */
  raw: string;
  /** Lower-cased, punctuation stripped, whitespace collapsed — used for matching. */
  text: string;
  style: SpeechStyle;
}

const WAKE_WORD = /^(?:(?:hey|hi|ok|okay|hello|हे|अरे)[\s,]+)?(?:sathi|saathi|sathy|साथी)(?:[\s,!.:]+|$)/iu;
const DEVANAGARI = /[ऀ-ॿ]/u;

// Words that only make sense as romanised Hindi; one is enough to treat the utterance as Hinglish.
const HINGLISH_MARKERS =
  /\b(meri|mera|mere|mujhe|muje|mujhko|batao|bataiye|bata do|bataye|kholo|khol do|kholiye|dikhao|dikha do|dikhaiye|kitne|kitni|kitna|kaunsi|kaun si|kaunse|kya|kyaa|haan|haa|nahi|nahin|chale|chala|chali|hui|hua|neend|nind|dawai|dawaiyan|dawaiyon|dawa|davai|dawaai|kaam|wapas|chalo|shuru|dobara|kal|aaj|abhi|bhejo|bhej|karo|kijiye|lagao|madad|bachao|raha|rahi|chahiye|kaise|khelo|aur|ki|ke|ko|hai|hain|mein|maine|mene|uthao|kaat|kato|band|sab|unki|unka|kiski|kisne|dhadkan|sehat|lijiye|batayiye)\b/;

/** Speech recognition writes Hindi with English words in Latin script ("बेटी को call करो"). The
 * call rules are whole-sentence patterns, so those words are matched in Devanagari. */
const MIXED_SCRIPT: [RegExp, string][] = [
  [/\bvideo ?call\b/g, 'वीडियो कॉल'],
  [/\bcall\b/g, 'कॉल'],
  [/\bphone\b/g, 'फोन'],
];

function unifyScript(text: string): string {
  return DEVANAGARI.test(text) ? MIXED_SCRIPT.reduce((t, [re, hi]) => t.replace(re, hi), text) : text;
}

export function parseUtterance(transcript: string): Utterance {
  const raw = transcript.normalize('NFC').trim().replace(/\s+/g, ' ').replace(WAKE_WORD, '').trim();
  const text = unifyScript(
    raw
      .toLowerCase()
      .replace(/[’`]/g, "'")
      .replace(/[^\p{L}\p{M}\p{N}'\s]/gu, ' ')
      .replace(/\s+/g, ' ')
      .trim(),
  );
  const latinWords = text.split(' ').filter((w) => /^[a-z']+$/.test(w));
  const markerHits = latinWords.filter((w) => HINGLISH_MARKERS.test(w)).length;
  // Two marker words, or one in a short utterance ("haan", "aur kal?"), means Hinglish.
  const style: SpeechStyle = DEVANAGARI.test(text) ? 'hi' : markerHits >= 2 || (markerHits === 1 && latinWords.length <= 4) ? 'hinglish' : 'en';
  return { raw, text, style };
}

const has = (s: string, ...res: RegExp[]) => res.some((r) => r.test(s));

// ---------- confirmation & option matching ----------

const YES =
  /^(?:(?:yes|yeah|yep|yup|ya|sure|ok|okay|confirm|confirmed|correct|right|do it|go ahead|please do|haan|han|haa|ha|hanji|haan ji|ji haan|ji|theek hai|thik hai|kar do|karo|bilkul|हाँ|हां|हा|जी|जी हाँ|जी हां|हाँ जी|हां जी|ठीक है|कर दो|करो|बिल्कुल)\s*)+(?:please|ji|जी)?$/;
const NO =
  /^(?:(?:no|nope|nah|don't|do not|cancel|stop|never ?mind|not now|nahi|nahin|na|mat karo|rehne do|rahne do|cancel karo|नहीं|ना|मत करो|रहने दो|रद्द करो|कैंसल|बस)\s*)+(?:please|ji|जी|thanks|thank you)?$/;

/** Only a clear yes or a clear no counts. Everything else is UNCLEAR and never executes anything. */
export function classifyConfirmation(text: string): 'YES' | 'NO' | 'UNCLEAR' {
  const t = text.trim();
  if (!t) return 'UNCLEAR';
  const yes = YES.test(t);
  const no = NO.test(t);
  if (yes && !no) return 'YES';
  if (no && !yes) return 'NO';
  return 'UNCLEAR';
}

const ORDINALS: [RegExp, number][] = [
  // Bare numbers count only when said alone ("the second one" must not match "one").
  [/\b(first|1st|pehla|pehli|pahla|pahli)\b|^(one|1)$|पहला|पहली|^एक$/, 0],
  [/\b(second|2nd|doosra|dusra|doosri|dusri)\b|^(two|2)$|दूसरा|दूसरी|^दो$/, 1],
  [/\b(third|3rd|teesra|tisra|teesri)\b|^(three|3)$|तीसरा|तीसरी|^तीन$/, 2],
  [/\b(fourth|4th|chautha|chauthi)\b|^(four|4)$|चौथा|चौथी|^चार$/, 3],
];

/** Picks one of `options` by (part of) its label or by position ("the second one", "doosra"). */
export function matchOption<T extends { label: string }>(text: string, options: T[]): T | undefined {
  const t = text.toLowerCase();
  const byName = options.filter((o) =>
    o.label
      .toLowerCase()
      .split(/[\s,()]+/)
      .filter((w) => w.length >= 3 && !/^\d/.test(w))
      .some((w) => new RegExp(`(^|\\s)${escapeRegex(w)}(\\s|$)`, 'u').test(t)),
  );
  if (byName.length === 1) return byName[0];
  if (byName.length > 1) {
    const exact = byName.filter((o) => t.includes(o.label.toLowerCase()));
    if (exact.length === 1) return exact[0];
    return undefined;
  }
  for (const [re, index] of ORDINALS) if (re.test(t) && options[index]) return options[index];
  return undefined;
}

export function escapeRegex(s: string): string {
  return s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

/** "my daughter", "mere bete ko", "मेरी बेटी" → "daughter" / "bete" / "बेटी". */
export function cleanTarget(target: string): string {
  return target
    .toLowerCase()
    .replace(/[^\p{L}\p{M}\p{N}'\s]/gu, ' ')
    .replace(/\b(my|the|to|please|now|right now|in the app|on the app|on phone|from the app|abhi|jaldi|zara|plz)\b/g, ' ')
    .replace(/\b(mujhe|muje|mujhko|mere|meri|mera|apne|apni|apna)\b/g, ' ')
    .replace(/(^|\s)(मुझे|मेरे|मेरी|मेरा|अपने|अपनी|अपना|को|से|अभी)(?=\s|$)/gu, ' ')
    .replace(/\b(ko|se|ji)\b/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

// ---------- the router ----------

const NAV_VERB =
  /\b(open|show|show me|go to|goto|take me to|navigate to|display|launch|bring up|see|view|kholo|khol do|kholiye|dikhao|dikha do|dikhaiye|chalo|le chalo|pe jao|par jao|kholna)\b|खोलो|खोल दो|दिखाओ|दिखा दो|चलो|ले चलो|पर जाओ|खोलिए|दिखाइए/;

const SCREEN_PATTERNS: [string, RegExp][] = [
  ['medicine_safety', /\b(medicine|medication|dawai|dawa) safety\b|\bsafety (screen|dashboard|page)\b|(दवा|दवाई|मेडिसिन).*(सुरक्षा|सेफ्टी)/],
  ['side_effect_report', /\b(report (a )?side effects?|side effects? report)\b|साइड इफेक्ट रिपोर्ट/],
  ['health_profile', /\b(health profile|allergies|allergy)\b|हेल्थ प्रोफाइल|एलर्जी/],
  ['add_medicine', /\b(add (a )?(new )?(medicine|medication)|nayi dawai)\b|नई दवा/],
  ['medicine_history', /\b(medicine|medication|dose|dawai) history\b|\bhistory of (my )?(medicines?|doses)\b|(दवा|दवाई).*(इतिहास|हिस्ट्री)/],
  ['today_schedule', /\b(today'?s? schedule|schedule|aaj ka schedule|medicine schedule|dosage schedule)\b|शेड्यूल|आज का कार्यक्रम/],
  ['emergency_contacts', /\bemergency contacts?\b|आपातकालीन संपर्क|इमरजेंसी कॉन्टैक्ट/],
  ['care_team', /\b(care team|care providers?|find care|my nurse|nurse)\b|केयर टीम|नर्स/],
  ['communication', /\b(calls?|call history|recent calls|missed calls?|family calls?|family connect|video calls?)\b|कॉल हिस्ट्री|मिस्ड कॉल/],
  ['chat', /\b(chat|family chat|messages|my messages|inbox)\b|चैट|मैसेज|संदेश/],
  ['find_caregivers', /\b(find (a )?caregivers?|find (a )?nurse|caregiver listings?)\b|केयरगिवर (ढूंढ|ढूँढ|खोज)/],
  ['health_tracker', /\b(health ?tracker|health logs?|health records?)\b|हेल्थ ट्रैकर/],
  ['wearables', /\b(health dashboard|health data|health screen|wearables?|smart ?watch|fitness|watch data|health)\b|हेल्थ|सेहत|स्वास्थ्य|स्मार्टवॉच/],
  ['activity', /\b(activity|activities)\b|गतिविधि|एक्टिविटी/],
  ['games', /\b(games?|khel)\b|गेम|खेल/],
  ['notifications', /\b(notifications?|notices?|soochna)\b|सूचना|नोटिफिकेशन/],
  ['alerts', /\b(alerts?|emergency alerts?)\b|अलर्ट/],
  ['caregiver_dashboard', /\b(caregiver dashboard|dashboard)\b|डैशबोर्ड/],
  ['family', /\b(family|parivar|linked elders?|my elders|elders|caregivers?)\b|परिवार/],
  ['edit_profile', /\bedit (my )?profile\b|प्रोफाइल बदल/],
  ['settings', /\b(settings?|setting)\b|सेटिंग/],
  ['profile', /\b(profile|my account|account)\b|प्रोफाइल|प्रोफ़ाइल/],
  ['voice', /\bvoice assistant\b/],
  ['medicines', /\b(medicines?|medications?|dawai|dawaiyan|dawa|pills|tablets)\b|दवा|दवाई|दवाइयाँ|दवाइयां|मेडिसिन/],
  ['home', /\b(home|home screen|home page|main screen|ghar)\b|होम|मुख्य पृष्ठ/],
];

function screenIn(text: string): string | undefined {
  return SCREEN_PATTERNS.find(([, re]) => re.test(text))?.[0];
}

function gameIn(text: string): GameKey | undefined {
  if (/\b(memory|match|matching|yaad)\b|मेमोरी|याद/.test(text)) return 'MEMORY_MATCH';
  if (/\b(pattern|patterns)\b|पैटर्न/.test(text)) return 'PATTERN_RECOGNITION';
  if (/\b(attention|focus|dhyan)\b|ध्यान|अटेंशन/.test(text)) return 'ATTENTION_EXERCISE';
  if (/\b(sequence|recall|order|kram)\b|सीक्वेंस|क्रम/.test(text)) return 'SEQUENCE_RECALL';
  return undefined;
}

function dayIn(text: string, metric?: WearableMetric): DayRef {
  if (/\b(week|weekly|hafte|hafta|haftey|saptah)\b|हफ्ते|हफ़्ते|सप्ताह/.test(text)) return 'WEEK';
  // "kal raat" / "last night" is the most recent night, i.e. the latest sleep record.
  if (metric === 'SLEEP' && /\b(last night|kal raat|raat)\b|कल रात|रात/.test(text)) return 'TODAY';
  if (/\b(yesterday|kal)\b|कल/.test(text)) return 'YESTERDAY';
  return 'TODAY';
}

function metricIn(text: string): WearableMetric | undefined {
  if (/\b(heart ?rate|pulse|heartbeat|heart beat|dhadkan|dhadakan|bpm)\b|धड़कन|धडकन|नब्ज|नब्ज़|हार्ट रेट|पल्स/.test(text)) return 'HEART_RATE';
  if (/\b(sleep|slept|sleeping|neend|nind|soya|soyi|soye|so paya|so payi)\b|नींद|सोया|सोई|सोए|स्लीप/.test(text)) return 'SLEEP';
  if (/\b(steps?|step count|walk|walked|walking|kadam|walk kiya|kitna chala|kitna chali|kitne chale|chale)\b|कदम|स्टेप|पैदल/.test(text)) return 'STEPS';
  return undefined;
}

function vitalIn(text: string): VitalKind | undefined {
  const mine = /\b(my|mera|meri|mere|last|latest|reading|readings)\b|मेरा|मेरी|मेरे/.test(text);
  const asked = mine || /\b(kitna|kitni|batao|bataiye)\b|कितना|कितनी|बताओ|बताइए/.test(text);
  // About a medicine, or asking what to do about a reading: not a request to read it out.
  if (!asked || /\b(medicines?|medication|tablets?|dawaa?i?|goli|high|low|control|reduce|lower|why|kyu?o?n|zyada|jyada|kam|badh\w*)\b|दवा|गोली|ज़्यादा|ज्यादा|क्यों|बढ़|कम/.test(text)) return undefined;
  if (/\b(blood pressure|bp)\b|ब्लड प्रेशर|बीपी/.test(text)) return 'BLOOD_PRESSURE';
  if (/\b(blood sugar|sugar level|sugar|blood glucose)\b|शुगर/.test(text)) return 'BLOOD_GLUCOSE';
  if (/\b(oxygen|spo2)\b|ऑक्सीजन/.test(text)) return 'BLOOD_OXYGEN';
  if (/\btemperature\b|तापमान/.test(text) && (mine || /\bbody\b|शरीर/.test(text))) return 'BODY_TEMPERATURE';
  return undefined;
}

/** "my mother's health", "meri mother ki report", "मेरी माँ की health" — someone else's data. */
const RELATIVE_DATA =
  /\b(mother|mom|mummy|maa|mata|mataji|father|dad|papa|pitaji|pita|wife|husband|brother|sister|son|daughter|beti|beta|bhai|behen|patni|pati|dadi|dada|nani|nana)(?:'s| ka| ki| ke)? (?:\w+ )?(health|medicines?|medication|dawaa?i?|report|steps|sleep|bp|sugar)\b|(माँ|मां|मम्मी|माता|पिता|पापा|पत्नी|पति|भाई|बहन|बेटी|बेटे|बेटा|दादी|दादा|नानी|नाना|mother|father|wife|husband) (?:का|की|के) (?:\S+ )?(health|medicines?|report|हेल्थ|सेहत|दवा|दवाई|दवाइयाँ|रिपोर्ट)/u;

// JS \b only knows ASCII word characters, so Devanagari words need an explicit boundary.
const QUESTION_START = /^(?:(?:what|whats|what's|why|how|when|who|which|is|are|can|could|should|does|do|kya|kyun|kyon|kaise|kab|kaun)\b|(?:क्या|क्यों|कैसे|कब|कौन)(?=\s|$))/;

/** Health problems people ask about. Only used to tell "a medicine for asthma" from "my medicines". */
export const HEALTH_PROBLEM =
  /\b(asthma|copd|bp|blood pressure|hypertension|diabet\w*|sugar|cholesterol|thyroid|uric acid|gout|arthritis|gathiya|osteoporosis|(joint|knee|back|neck|leg|body|stomach|muscle) ?(pain|ache)|fever|bukha+r|headache|migraine|dard|pain|cold|cough|kha+nsi|zukam|jukam|sardi|acidity|gas|constipation|kabz|kabj|diarrh?oea|loose motions?|dast|vomiting|ulti|itching|khujli|allergy|an(a)?emia|glaucoma|sleep|neend|weakness|kamzori|chakkar|dizziness)\b|अस्थमा|दमा|बीपी|ब्लड प्रेशर|शुगर|डायबिटीज|मधुमेह|कोलेस्ट्रॉल|थायराइड|गठिया|बुखार|दर्द|खांसी|खाँसी|जुकाम|ज़ुकाम|सर्दी|एसिडिटी|गैस|कब्ज|दस्त|उल्टी|खुजली|एलर्जी|नींद|कमजोरी|कमज़ोरी|चक्कर/;
const MEDICINE_WORD = /\b(medicines?|medications?|tablets?|pills?|syrup|dawai|dawaiyan|dawa|davai|goli|ilaj|treatment)\b|दवा|गोली|इलाज|मेडिसिन|टैबलेट/;
/** The person's own medicines, doses or times. */
const OWN_MEDICINE =
  /\b(my|meri|mera|mere|apni)\b.{0,25}\b(medicines?|medications?|tablets?|pills?|dawai|dawaiyan|dawa|goli)\b|\b(do i (take|have)|did i|have i|today|aaj|tonight|next|agli|when|kab|missed|remind\w*|history|safety|list|side effects?)\b|(मेरी|मेरे|अपनी).{0,25}(दवा|गोली)|आज|कब(?!्ज)|अगली/;
const CANT_SLEEP = /\b(can'?t|cannot|can not|unable to|not able to|couldn'?t|don'?t|trouble|difficulty|problem) (in )?(get )?(to )?sleep\w*|\binsomnia\b|\b(neend|nind) (nahi|nahin|na|kyu?o?n nahi)\b(?!.*\b(report|data|kitni|kitne)\b)|नींद (नहीं|क्यों नहीं|न )/;
const MEDICINE_FINISHED = /\b(medicines?|tablets?|pills|dawai|dawaiyan|dawa|goli)\b.{0,12}\b(is |are |has |have )?(finished|over|run out|khatam|khatm)\b|\b(ran|run|running) out of\b.*\b(medicines?|tablets?|pills)\b|(दवा|दवाई|गोली).{0,10}(खत्म|ख़त्म)/;

/** "I missed my tablet, what should I do?" wants advice, not the list of missed doses. */
const MISSED_WHAT_NOW = /^(?=.*(\b(missed|miss|forgot|skipped|chhoot|chhut|bhool)|छूट|भूल|मिस))(?=.*(\b(dose|medicines?|tablets?|pills?|dawai|dawa|goli)\b|दवा|गोली|खुराक|डोज)).*(\b(what (to|should i|do i|shall i|can i) do|what now|kya (karu|karun|karoon|karna|karein))\b|क्या कर(ूँ|ूं|ना|ें))/;

/** A health question for the informational AI, which answers with its own safety checks. */
function isHealthAdvice(text: string): boolean {
  if (CANT_SLEEP.test(text) || MEDICINE_FINISHED.test(text) || MISSED_WHAT_NOW.test(text)) return true;
  return MEDICINE_WORD.test(text) && HEALTH_PROBLEM.test(text) && !OWN_MEDICINE.test(text);
}

export function routeCommand(u: Utterance, role: 'ELDER' | 'CAREGIVER'): Command {
  const { text, raw } = u;
  if (!text) return { category: 'UNKNOWN' };

  // 1. Conversation control.
  if (/^(stop|stop it|stop talking|stop speaking|quiet|be quiet|shut up|silence|ruko|ruk jao|bas|bas karo|chup|chup raho|chup ho jao)$|^(रुको|रुक जाओ|बस|बस करो|चुप|चुप रहो)$/.test(text)) {
    return { category: 'CONVERSATION_CONTROL', name: 'STOP' };
  }
  if (/^(cancel|cancel it|cancel that|never ?mind|forget it|leave it|rehne do|rahne do|chhodo|chodo|mat karo|cancel karo)$|^(रद्द करो|रहने दो|छोड़ो|कैंसल|कैंसल करो|मत करो)$/.test(text)) {
    return { category: 'CONVERSATION_CONTROL', name: 'CANCEL' };
  }
  if (/\b(repeat|repeat that|say (that|it) again|again please|one more time|what did you say|phir se (bolo|batao)|fir se (bolo|batao)|dobara (bolo|batao)|repeat karo)\b|दोबारा|दुबारा|फिर से बोलो|फिर से बताओ/.test(text)) {
    return { category: 'CONVERSATION_CONTROL', name: 'REPEAT' };
  }
  if (/\b(what can you do|what can i (say|ask)|how (can|do) (you|i) (help|use)|what do you do|tum kya kar sakte|aap kya kar sakte|kya kya kar sakte|kya kar sakti ho|kya kar sakte ho)\b|(तुम|आप) क्या कर सकते|क्या क्या कर सकते/.test(text)) {
    return { category: 'CONVERSATION_CONTROL', name: 'CAPABILITIES' };
  }

  // 2. Messages (before SOS: the message text itself may say "I need help").
  const message = matchMessage(raw);
  if (message) return message;

  // 3. Call control (incoming/active in-app calls).
  if (/^(please )?(answer|accept|pick up|pickup|receive|take)( the| this| that)?( incoming)?( video)? call$|\bcall (uthao|utha lo|utha do|receive karo|accept karo|pick karo)\b|(कॉल|फोन|फ़ोन) (उठाओ|उठा लो|रिसीव करो)/.test(text)) {
    return { category: 'COMMUNICATION', name: 'ANSWER_CALL' };
  }
  if (/^(please )?(reject|decline|ignore)( the| this| that)?( incoming)?( video)? call$|\bcall (mat uthao|reject karo|decline karo)\b|(कॉल|फोन) (मत उठाओ|रिजेक्ट करो)/.test(text)) {
    return { category: 'COMMUNICATION', name: 'REJECT_CALL' };
  }
  if (/^(please )?(end|hang up|disconnect|cut|finish|stop)( the| this| that| my)?( video)? call$|^hang up$|\bcall (band karo|kaat do|kato|khatam karo|end karo|cut karo)\b|(कॉल|फोन|फ़ोन) (काटो|काट दो|बंद करो|खत्म करो)/.test(text)) {
    return { category: 'COMMUNICATION', name: 'END_CALL' };
  }
  const chatWith = text.match(/\b(?:open )?chat with (.+)$|^(.+?) (?:se|ke saath) chat\b|^(.+?) (?:से) चैट/);
  if (chatWith) return { category: 'COMMUNICATION', name: 'OPEN_CHAT', target: (chatWith[1] ?? chatWith[2] ?? chatWith[3] ?? '').trim() };
  if (/\b(family chat|open (my )?(chat|messages)|show (my )?messages|chat (kholo|dikhao)|messages? (kholo|dikhao|dikhaiye))\b|चैट खोलो|मैसेज दिखाओ|संदेश दिखाओ/.test(text)) {
    return { category: 'COMMUNICATION', name: 'OPEN_CHAT' };
  }

  // 4. Emergency contacts (a call or a screen, not an SOS).
  if (/\bemergency contacts?\b|इमरजेंसी कॉन्टैक्ट|आपातकालीन संपर्क/.test(text)) {
    if (/\b(call|phone|ring|dial)\b|(कॉल|फोन|फ़ोन)/.test(text)) return { category: 'CALL_CONTACT', name: 'EMERGENCY_CONTACT', media: 'AUDIO' };
    return { category: 'NAVIGATION', screen: 'emergency_contacts' };
  }

  // 5. SOS words. Never triggers the SOS itself — only opens the confirmation screen.
  if (/\b(help me|i need help|need help|help help|emergency|sos|i'?ve fallen|i have fallen|i fell(?! (asleep|sick|ill|in love))|fallen down|call for help|save me|bachao|bacha lo|madad|madad karo|madad chahiye)\b|^help$|मदद|बचाओ|आपातकाल|इमरजेंसी/.test(text)) {
    return { category: 'EMERGENCY_SOS', name: 'SOS' };
  }

  // 6. Language change.
  const lang = /\b(hindi)\b|हिंदी|हिन्दी/.test(text) ? 'hi' : /\b(english|angrezi)\b|अंग्रेज़ी|अंग्रेजी|इंग्लिश/.test(text) ? 'en' : undefined;
  if (lang && /\b(language|bhasha|speak|talk|reply|answer|baat|bolo|switch|change|set)\b|भाषा|बात करो|बोलो|बदलो/.test(text)) {
    return { category: 'PROFILE_SETTINGS', name: 'SET_LANGUAGE', language: lang };
  }

  // 7. Calls.
  const video = text.match(/\bvideo ?call (?:to )?(.+)$|^(.+?) (?:ko )?video ?call(?: karo| lagao| kar do| kijiye| karna| karna hai| karni hai| karo na)?$|^(.+?) को वीडियो ?कॉल(?: करो| लगाओ| कर दो| कीजिए| करना है| करनी है)?$|वीडियो ?कॉल (.+)$/);
  if (video) return { category: 'CALL_CONTACT', name: 'CALL', media: 'VIDEO', target: (video[1] ?? video[2] ?? video[3] ?? video[4] ?? '').trim() };
  const phone = /\b(phone|dial|mobile|number)\b|फोन नंबर/.test(text) && !/\bapp\b/.test(text);
  const call = text.match(
    /^(?:please )?(?:(?:i want to|i need to|i would like to|i'd like to|can you|could you|will you) )?(?:please )?(?:call|phone|ring|dial)(?: up)? (?:to )?(.+)$|^(.+?) ko (?:call|phone|fon|fone)(?: karo| lagao| kar do| kijiye| milao| karna| karna hai| karni hai| karna chahta hoon| karna chahti hoon| karo na)?$|^(.+?) को (?:कॉल|फोन|फ़ोन)(?: करो| लगाओ| कर दो| मिलाओ| कीजिए| करना है| करनी है| करना चाहता हूँ| करना चाहती हूँ)?$/,
  );
  if (call) return { category: 'CALL_CONTACT', name: phone ? 'PHONE' : 'CALL', media: 'AUDIO', target: (call[1] ?? call[2] ?? call[3] ?? '').trim() };

  // 8. Medicine changes are never made by voice.
  if (
    /\b(increase|decrease|reduce|lower|raise|double|halve|stop taking|discontinue|quit|change (my )?(dose|dosage)|badha do|badhao|kam kar do|kam karo|band kar do|band karna)\b.*\b(dose|dosage|medicine|medication|tablet|pill|dawai|dawa|goli)\b|\b(dose|dosage|medicine|medication|dawai|dawa)\b.*\b(increase|decrease|reduce|badha do|badhao|kam kar do|kam karo|band kar do|stop)\b|\b(stop taking|quit taking|discontinue|dawai band kar|dawa band kar)\b|\bhow (much|many)\b.*\b(should|can) i take\b|(दवा|दवाई|खुराक|डोज).*(बढ़ा|बढा|कम कर|बंद कर)|(बढ़ा|कम कर|बंद कर).*(दवा|दवाई|खुराक)/.test(
      text,
    )
  ) {
    return { category: 'MEDICINE_QUERY', name: 'REFUSE_CHANGE' };
  }

  // 8b. Caregiver visits booked through Find Caregivers. Booking, changing and cancelling are done
  // by the person on the screen; the assistant reads the bookings and opens it.
  if (
    /\b(book|hire|find|search|need|want)\b.*\b(caregivers?|care ?takers?|nurses?|attendants?)\b(?!.*\b(call|message|dashboard)\b)|\b(caregiver|nurse|attendant|care ?taker)\b.*\b(book|dhoondo|dhundo|dhoondna|chahiye)\b|(केयरगिवर|नर्स|caregiver|nurse|attendant).*(बुक|book|ढूंढ|ढूँढ|चाहिए)|\bbook (an? )?(appointment|visit)\b/.test(text)
  ) {
    return { category: 'BOOKING_QUERY', name: 'FIND' };
  }
  if (/\b(bookings?|appointments?|upcoming visits?|my visits?)\b|बुकिंग|अपॉइंटमेंट|\b(nurse|caregiver|attendant)\b.*\b(come|coming|aayeg[ai]|aaegi|aayenge)\b|(नर्स|केयरगिवर|nurse|caregiver).*(कब|आएग)/.test(text)) {
    return { category: 'BOOKING_QUERY', name: /\b(cancel|reschedule|change|postpone|badal\w*)\b|रद्द|कैंसल|बदल/.test(text) ? 'CHANGE' : 'LIST' };
  }

  // 9. Symptom reports.
  const isQuestion = QUESTION_START.test(text);
  if (
    !isQuestion &&
    (/\b(i('m| am)? (having|getting|got) (a |some )?side effects?|i think (i have|i'm having) (a )?side effects?|i (feel|am feeling|'m feeling|felt) (sick|dizzy|unwell|weak|nauseous|drowsy|tired|giddy)|i (have|got|'ve got) (a |an )?(rash|headache|stomach ?ache|stomach pain|upset stomach|diarrh(o)?ea|loose motions?|itching|cough|body ache)|(feeling|felt) (dizzy|sick|nauseous|unwell) after)\b/.test(text) ||
      /\b(chakkar|ulti|ultee|khujli|sar ?dard|sir ?dard|pet ?dard|ji machla|ji mitla|kamzori|ghabrahat)\b/.test(text) ||
      (/\b(dizzy|dizziness|nausea|nauseous|vomit\w*|rash|itch\w*|headache|stomach ?ache|drows\w*|weakness|giddiness)\b/.test(text) && /\b(ho raha|ho rahi|ho rahe|lag raha|lag rahi|hai|after|baad|since)\b|हो रह|लग रह|के बाद|है/.test(text)) ||
      /चक्कर|उल्टी|जी मिचला|दस्त|खुजली|सिर दर्द|पेट दर्द|कमजोरी|कमज़ोरी|घबराहट/.test(text))
  ) {
    return { category: 'SIDE_EFFECT_REPORT' };
  }

  // 10. Confirming a dose ("I took my medicine") — a statement, never a question.
  if (!isQuestion) {
    if (/\b(skip|skipping|skipped)\b.*\b(dose|medicine|medication|tablet|pill|dawai)\b|\b(dose|dawai|medicine)\b.*\bskip\b|(दवा|दवाई|खुराक).*(छोड़|स्किप)/.test(text)) {
      return { category: 'DOSE_ACTION', name: 'SKIPPED' };
    }
    if (
      /^(i|i've|i have|i just|just|ive)\b.*\b(took|taken|had|swallowed)\b.*\b(medicine|medicines|medication|tablet|tablets|pill|pills|dose|doses)\b/.test(text) ||
      /\bmark\b.*\b(as )?taken\b/.test(text) ||
      /\b(maine|mene|main ne|maine abhi)\b.*\b(dawai|dawa|davai|dawaai|medicine|goli|tablet|dose)\b.*\b(le li|le liya|kha li|kha liya|li|liya|khayi|khai|le li hai|kha li hai)\b/.test(text) ||
      /^(dawai|dawa|medicine|goli|tablet) (le li|kha li|le liya|kha liya)\b/.test(text) ||
      /(मैंने|मेने|मैने).*(दवा|दवाई|गोली|मेडिसिन|टैबलेट|medicine|tablet|dose).*(ले ली|ले लिया|खा ली|खा लिया)|^(दवा|दवाई|गोली) (ले ली|खा ली)/.test(text)
    ) {
      return { category: 'DOSE_ACTION', name: 'TAKEN', target: text };
    }
  }

  // 11. Caregiver questions about their linked elders. An elder asking for a relative's data must
  // not be shown their own instead; the service answers that it isn't available.
  if (role === 'ELDER' && RELATIVE_DATA.test(text)) return { category: 'CAREGIVER_QUERY', name: 'OPEN_ELDER' };
  if (role === 'CAREGIVER') {
    const openElder =
      text.match(/^(?:please )?(?:open|show|go to|show me)? ?(?:the )?(.+?)(?:'s|s'| ka| ki| ke) (health|wearable|medicine|medicines|medication|safety|care team|care providers?)\b/) ??
      text.match(/^(.+?) (?:का|की|के) (health|medicines?|safety|हेल्थ|सेहत|दवा|दवाई|दवाइयाँ)/u);
    if (openElder?.[1] && openElder[2] && !/^(my|me|mera|meri|mere|मेरा|मेरी|मेरे)$/.test(openElder[1].trim())) {
      const kind = openElder[2];
      const screen = /health|wearable|हेल्थ|सेहत/.test(kind) ? 'elder_health' : /care/.test(kind) ? 'elder_care_team' : 'elder_safety';
      return { category: 'CAREGIVER_QUERY', name: 'OPEN_ELDER', target: openElder[1].trim(), screen };
    }
    if (/\b(safety alerts?|unresolved|medication (alerts?|concerns?)|safety concerns?|medicine alerts?)\b|(सुरक्षा|सेफ्टी).*(अलर्ट|चेतावनी)/.test(text)) {
      return { category: 'CAREGIVER_QUERY', name: 'SAFETY_ALERTS' };
    }
    if (/\b(who|whose|kiski|kisne|kis ki|kis ne|anyone|somebody|someone)\b.*\b(miss|missed|nahi li)\b|\bmissed (doses?|medicines?)\b|किसकी.*(छूट|मिस)|किसने.*(नहीं ली)/.test(text)) {
      return { category: 'CAREGIVER_QUERY', name: 'MISSED' };
    }
    if (/\b(adherence|compliance)\b|पालन/.test(text)) return { category: 'CAREGIVER_QUERY', name: 'ADHERENCE' };
    if (/\b(summary|overview|update|status|how (is|are) (my )?\w+|kaise hain|kaisi hain|kaise hai|kaisi hai|haal)\b|सारांश|समरी|कैसे हैं|कैसी हैं|हाल/.test(text)) {
      return { category: 'CAREGIVER_QUERY', name: 'SUMMARY' };
    }
  }

  // 11b. "Which medicine is good for asthma?", "I can't sleep": advice, not the person's own data.
  if (isHealthAdvice(text)) return { category: 'GENERAL_QUESTION', target: text };

  // 12. Medicine status.
  if (/\b(missed|miss|misses|miss hui|miss hua|miss hue|miss ho gayi|miss ho gai|chhoot|chhut|chut gayi|reh gayi|rah gayi)\b|छूट|मिस/.test(text) && /\b(dose|doses|medicine|medicines|medication|dawai|dawa|goli|tablet)\b|दवा|दवाई|खुराक|डोज/.test(text)) {
    return { category: 'MEDICINE_STATUS', name: 'MISSED' };
  }
  if (/\b(did i take|have i taken|have i had|did i have|kya maine|kya mene|kya main ne|took my (medicine|medication|pills?|tablets?))\b|क्या (मैंने|मेने|मैने).*(दवा|दवाई)|(दवा|दवाई).*ली\s*(है|क्या)?$/.test(text)) {
    return { category: 'MEDICINE_STATUS', name: 'TAKEN_TODAY' };
  }

  // 13. Reminders.
  if (/\b(change|update|edit|move|set|badlo|badal do|badal|shift)\b.*\b(reminder|reminders|alarm|medicine time|dose time|timing|samay)\b|\b(reminder|alarm)\b.*\b(change|badlo|badal|update)\b|(रिमाइंडर|समय).*(बदलो|बदल दो|बदलना)/.test(text)) {
    return { category: 'REMINDER_MANAGEMENT', name: 'CHANGE', target: text };
  }
  if (/\b(reminder|notification) settings?\b|रिमाइंडर सेटिंग/.test(text)) return { category: 'REMINDER_MANAGEMENT', name: 'SETTINGS' };
  if (/\b(next|upcoming|agli|agla|agle)\b.*\b(dose|medicine|reminder|dawai|dawa|goli)\b|\b(reminders?)\b|\bwhen\b.*\b(next|my)\b.*\b(medicine|dose)\b|(अगली|अगला).*(दवा|खुराक|डोज|रिमाइंडर)|रिमाइंडर/.test(text)) {
    return { category: 'REMINDER_MANAGEMENT', name: 'UPCOMING' };
  }

  // 14. Health & wearable data.
  if (/\b(health (summary|report|update|status)|how is my health|meri health|mera health|sehat kaisi|health kaisi|health batao|sehat batao)\b|(सेहत|स्वास्थ्य|हेल्थ|health).*(कैसी|बताओ|सारांश|रिपोर्ट)/.test(text)) {
    return { category: 'HEALTH_QUERY', name: 'SUMMARY' };
  }
  const vital = vitalIn(text);
  if (vital) return { category: 'HEALTH_QUERY', name: 'VITAL', vital };
  const metric = metricIn(text);
  if (metric) {
    const show = NAV_VERB.test(text) || /\b(report|graph|chart|history)\b|रिपोर्ट/.test(text);
    return { category: 'WEARABLE_QUERY', metric, day: dayIn(text, metric), show };
  }

  // 15. Games & activity.
  if (/\b(game|games|khel)\b.*\b(results?|scores?|history|performance|kaisa)\b|\bmy scores?\b|(गेम|खेल).*(स्कोर|नतीजे|परिणाम)/.test(text)) {
    return { category: 'ACTIVITY_QUERY', name: 'GAME_RESULTS' };
  }
  const game = gameIn(text);
  if (/\b(how (to|do i|do you) play|instructions?|rules|kaise khel\w*|explain)\b|कैसे खेल|नियम/.test(text) && (game || /\bgames?\b|गेम|खेल/.test(text))) {
    return { category: 'GAME_CONTROL', name: 'INSTRUCTIONS', game };
  }
  if (game && (/\b(start|play|begin|open|launch|khelo|khelna|shuru|chalao|kholo|game)\b|खेलो|शुरू|खोलो|गेम/.test(text) || text.split(' ').length <= 3)) {
    return { category: 'GAME_CONTROL', name: 'OPEN', game };
  }
  if (/\b(play a game|let'?s play|games?|khel|khelna)\b|गेम|खेल/.test(text) && (NAV_VERB.test(text) || /\b(play|khelna|khelo|start)\b|खेलो|खेलना/.test(text) || text.split(' ').length <= 3)) {
    return { category: 'GAME_CONTROL', name: 'LIST' };
  }
  if (/\b(how active|my activity|activity (today|this week|history|report)|how am i doing|how have i been doing)\b|(गतिविधि|एक्टिविटी)/.test(text) && !NAV_VERB.test(text)) {
    return { category: 'ACTIVITY_QUERY', name: 'ACTIVITY' };
  }

  // 16. Medicines.
  if (/\bprescription\b|प्रिस्क्रिप्शन|पर्चा|पर्ची/.test(text)) return { category: 'MEDICINE_QUERY', name: 'PRESCRIPTION', target: text };
  if (/\b(medicine|medication|dose|dawai) history\b|\bhistory of (my )?(medicines?|doses)\b|(दवा|दवाई).*(इतिहास|हिस्ट्री)/.test(text)) {
    return { category: 'NAVIGATION', screen: 'medicine_history' };
  }
  if (/\b(medicine|medication|dawai|dawa) safety\b|\bsafety (screen|dashboard)\b|(दवा|दवाई|मेडिसिन).*(सुरक्षा|सेफ्टी)/.test(text)) {
    return { category: 'NAVIGATION', screen: 'medicine_safety' };
  }
  if (/\b(what is|what's|whats|what does|what are|used for|use of|uses of|use for|what for|purpose of|why do i take|tell me about|side effects?|kis kaam|kis liye|kisliye|kyon leta|kyu leta|kyun leti|kyon leti|ke baare|ke bare|ki jaankari|jankari|cause|causes)\b|किस काम|किसलिए|के बारे में|साइड इफेक्ट|दुष्प्रभाव|जानकारी/.test(text)) {
    // A knowledge question: the service decides whether it names one of the elder's medicines,
    // asks which medicine is meant, or passes it on as a general question.
    return { category: 'MEDICINE_QUERY', name: 'INFO', target: text };
  }
  if (/\b(medicines?|medications?|pills|tablets|dawai|dawaiyan|dawaiyon|davaiyan|dawa)\b|दवा|दवाई|दवाइयाँ|दवाइयां|मेडिसिन/.test(text) && !NAV_VERB.test(text)) {
    return { category: 'MEDICINE_QUERY', name: 'LIST_TODAY' };
  }

  // 17. Navigation.
  if (/^(go back|back|go to the previous screen|previous screen|previous|wapas|wapas jao|wapas chalo|peeche|peeche jao|pichhe jao|pichle screen)$|^(वापस|वापस जाओ|वापस चलो|पीछे|पीछे जाओ)$/.test(text)) {
    return { category: 'NAVIGATION', screen: 'BACK' };
  }
  if (/\b(go|take me|return|back|get me)\b.*\bhome\b|^home$|\bhome (screen|page)\b|\bhome (jao|chalo|kholo|par jao|pe jao)\b|\bghar (jao|chalo)\b|होम|मुख्य पृष्ठ/.test(text)) {
    return { category: 'NAVIGATION', screen: 'home' };
  }
  const screen = screenIn(text);
  if (screen && (NAV_VERB.test(text) || text.split(' ').length <= 3)) {
    if (screen === 'games') return { category: 'GAME_CONTROL', name: 'LIST' };
    if (screen === 'chat') return { category: 'COMMUNICATION', name: 'OPEN_CHAT' };
    return { category: 'NAVIGATION', screen };
  }

  // 18. Anything question-like goes to the informational AI (never actions).
  if (isQuestion || /\?$/.test(raw) || /\b(batao|bataiye|samjhao|explain)\b|बताओ|समझाओ/.test(text)) {
    return { category: 'GENERAL_QUESTION', target: text };
  }
  return { category: 'UNKNOWN' };
}

const MESSAGE_PATTERNS: RegExp[] = [
  /^(?:please )?(?:send|write)(?: a)? (?:message|msg|text|note) to (.+?)(?:,? (?:saying|that says|that|telling (?:him|her|them))[:,]? (.+))?$/i,
  /^(?:please )?(?:send|write) (.+?) (?:a )?(?:message|msg|text)(?:,? (?:saying|that says|that)[:,]? (.+))?$/i,
  /^(?:please )?(?:message|text|tell) (.+?),? (?:saying|that)[:,]? (.+)$/i,
  /^(.+?) ko (?:message|msg|sandesh|text|massage)(?: bhejo| bhej do| bhejiye| karo| kar do| send karo)(?:,? (?:ki|ke) (.+))?$/i,
  /^(.+?) ko (?:bolo|batao|bata do|keh do|kaho|bol do)(?: ki)? (.+)$/i,
  /^(.+?) को (?:मैसेज|संदेश|मेसेज|message|msg)(?: भेजो| भेज दो| भेजिए| करो)(?:,? कि (.+))?$/u,
  /^(.+?) को (?:बोलो|बताओ|बता दो|कह दो|बोल दो)(?: कि)? (.+)$/u,
];

function matchMessage(raw: string): Command | undefined {
  const r = raw.replace(/[.!?।]+$/u, '').trim();
  for (const re of MESSAGE_PATTERNS) {
    const m = r.match(re);
    if (m) {
      const target = m[1]?.trim();
      // "tell me about ..." is a question, not a message to "me".
      if (!target || /^(me|mujhe|muje|मुझे)$/i.test(target)) continue;
      const body = m[2]?.trim().replace(/^["'“]|["'”]$/g, '');
      return { category: 'COMMUNICATION', name: 'SEND_MESSAGE', target, body: body || undefined };
    }
  }
  return undefined;
}
