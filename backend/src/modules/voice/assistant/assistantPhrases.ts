import { appTimeZone } from '../../../common/utils/dateRange';
import type { GameKey, SpeechStyle, VitalKind } from './commandRouter';

/** Spoken replies in English, Hindi (Devanagari) and Hinglish (romanised Hindi, spoken with an
 * Indian-English voice). Every reply states facts or asks a question; none gives medical advice. */
export interface DoseLine {
  name: string;
  dosage: string;
  time: string;
  status: string;
}

export interface ElderLine {
  name: string;
  taken: number;
  total: number;
  missed: string[];
  openConcerns: number;
  concernTitles: string[];
  emergency: boolean;
}

export interface Phrases {
  unknown(): string;
  capabilities(role: 'ELDER' | 'CAREGIVER'): string;
  ok(): string;
  cancelled(): string;
  nothingToRepeat(): string;
  sayYesOrNo(question: string): string;
  notDoneUnclear(): string;
  didntGetOption(question: string): string;
  notForYourAccount(): string;
  sos(): string;
  emergencyRedFlag(): string;
  caregiverEmergency(): string;

  noMedicines(): string;
  medsTodayCount(n: number): string;
  medsTodayNone(): string;
  medsDetails(lines: DoseLine[]): string;
  takenToday(taken: number, total: number): string;
  missedToday(names: string[]): string;
  noneMissed(): string;
  nextDose(line: DoseLine, tomorrow: boolean): string;
  noUpcoming(): string;
  confirmDose(line: DoseLine, status: 'TAKEN' | 'SKIPPED'): string;
  whichDose(labels: string[]): string;
  doseDone(name: string, status: 'TAKEN' | 'SKIPPED'): string;
  doseTooEarly(name: string, time: string): string;
  noDoseDue(): string;
  doseNotRecorded(reason: string): string;
  safetyNote(): string;
  caregiverCannotMarkDose(): string;
  whichMedicine(names: string[]): string;
  refuseMedicineChange(): string;
  aiUnavailable(): string;
  sideEffectFailed(): string;
  openingPrescription(name: string): string;
  reminderChangeConfirm(name: string): string;
  openingReminderSettings(): string;

  demoPrefix(): string;
  stepsDay(n: number | null, yesterday: boolean): string;
  sleepLastNight(minutes: number | null): string;
  heartRate(bpm: number | null, at: string | null, range: { min: number; max: number } | null): string;
  healthSummary(steps: number | null, sleepMinutes: number | null, bpm: number | null, taken: number, total: number): string;
  healthReadFailed(): string;
  vital(kind: VitalKind, value: string | null, when: string): string;

  bookings(count: number, next: { service: string; name: string; when: string; elder: string | null } | null): string;
  bookingChange(): string;
  bookingsFailed(): string;

  activity(activeDays: number, totalDays: number): string;
  gameResults(count: number, last: { name: string; score: number } | null): string;
  openingGame(name: string): string;
  openingGames(): string;
  gameInstructions(game: GameKey): string;
  gameInstructionsGeneral(): string;

  opening(label: string): string;
  goingBack(): string;
  goingHome(): string;
  screenNotAvailable(): string;

  languageConfirm(lang: 'en' | 'hi'): string;
  languageChanged(lang: 'en' | 'hi'): string;

  callAppConfirm(name: string, media: 'AUDIO' | 'VIDEO'): string;
  callAppOfflineConfirm(name: string, media: 'AUDIO' | 'VIDEO'): string;
  callPhoneConfirm(name: string): string;
  callingApp(name: string, media: 'AUDIO' | 'VIDEO'): string;
  callingPhone(name: string): string;
  noContact(target: string): string;
  noEmergencyContact(): string;
  whichContact(names: string[]): string;
  noFamilyLinked(): string;
  messageAskBody(name: string): string;
  messageConfirm(name: string, body: string): string;
  messageSent(name: string): string;
  messageHelpHint(): string;
  openingChat(name?: string): string;
  answeringCall(): string;
  rejectingCall(): string;
  endingCall(): string;

  noElders(): string;
  elderSummary(rows: ElderLine[]): string;
  missedByElder(rows: ElderLine[]): string;
  safetyAlerts(rows: ElderLine[]): string;
  adherenceToday(rows: ElderLine[]): string;
  whichElder(names: string[]): string;
  openingElder(name: string, label: string): string;
}

const list = (items: string[], and: string) => (items.length <= 1 ? items.join('') : `${items.slice(0, -1).join(', ')} ${and} ${items[items.length - 1]}`);
const or = (items: string[], word: string) => list(items, word);

export function hm(minutes: number, style: SpeechStyle): string {
  const h = Math.floor(minutes / 60);
  const m = Math.round(minutes % 60);
  if (style === 'hi') return h ? `${h} घंटे${m ? ` ${m} मिनट` : ''}` : `${m} मिनट`;
  if (style === 'hinglish') return h ? `${h} ghante${m ? ` ${m} minute` : ''}` : `${m} minute`;
  return h ? `${h} hour${h === 1 ? '' : 's'}${m ? ` ${m} minutes` : ''}` : `${m} minutes`;
}

export function clock(date: Date, style: SpeechStyle): string {
  if (style === 'hi') {
    return `${new Intl.DateTimeFormat('hi-IN', { timeZone: appTimeZone(), hour: 'numeric', minute: '2-digit', hourCycle: 'h23' }).format(date)} बजे`;
  }
  return new Intl.DateTimeFormat('en-IN', { timeZone: appTimeZone(), hour: 'numeric', minute: '2-digit', hour12: true }).format(date);
}

/** "Mon, 7 Dec, 10:00 am" / "सोम, 7 दिस॰, 10:00 बजे". */
export function dayAndClock(date: Date, style: SpeechStyle): string {
  const day = new Intl.DateTimeFormat(style === 'hi' ? 'hi-IN' : 'en-IN', { timeZone: appTimeZone(), weekday: 'long', day: 'numeric', month: 'long' }).format(date);
  return `${day}, ${clock(date, style)}`;
}

const VITAL_NAMES: Record<VitalKind, Record<SpeechStyle, string>> = {
  BLOOD_PRESSURE: { en: 'blood pressure', hi: 'ब्लड प्रेशर', hinglish: 'blood pressure' },
  BLOOD_GLUCOSE: { en: 'blood sugar', hi: 'ब्लड शुगर', hinglish: 'blood sugar' },
  BODY_TEMPERATURE: { en: 'temperature', hi: 'तापमान', hinglish: 'temperature' },
  BLOOD_OXYGEN: { en: 'blood oxygen', hi: 'ब्लड ऑक्सीजन', hinglish: 'blood oxygen' },
};

const num = (n: number) => Math.round(n).toLocaleString('en-IN');

const GAME_NAMES: Record<GameKey, Record<SpeechStyle, string>> = {
  MEMORY_MATCH: { en: 'Memory Match', hi: 'मेमोरी मैच', hinglish: 'Memory Match' },
  PATTERN_RECOGNITION: { en: 'Pattern Recognition', hi: 'पैटर्न पहचान', hinglish: 'Pattern Recognition' },
  ATTENTION_EXERCISE: { en: 'Attention Exercise', hi: 'ध्यान अभ्यास', hinglish: 'Attention Exercise' },
  SEQUENCE_RECALL: { en: 'Sequence Recall', hi: 'क्रम याद करें', hinglish: 'Sequence Recall' },
};
export const gameName = (g: GameKey, s: SpeechStyle) => GAME_NAMES[g][s];

const SCREEN_LABELS: Record<string, Record<SpeechStyle, string>> = {
  home: { en: 'Home', hi: 'होम', hinglish: 'Home' },
  medicines: { en: 'your medicines', hi: 'आपकी दवाइयाँ', hinglish: 'aapki medicines' },
  today_schedule: { en: "today's schedule", hi: 'आज का शेड्यूल', hinglish: 'aaj ka schedule' },
  medicine_history: { en: 'your medicine history', hi: 'दवा का इतिहास', hinglish: 'medicine history' },
  medicine_safety: { en: 'medicine safety', hi: 'दवा सुरक्षा', hinglish: 'medicine safety' },
  side_effect_report: { en: 'the side-effect report', hi: 'साइड इफेक्ट रिपोर्ट', hinglish: 'side effect report' },
  health_profile: { en: 'your health profile', hi: 'आपकी हेल्थ प्रोफाइल', hinglish: 'aapki health profile' },
  add_medicine: { en: 'add medicine', hi: 'नई दवा जोड़ें', hinglish: 'nayi medicine add karna' },
  wearables: { en: 'your health dashboard', hi: 'आपका हेल्थ डैशबोर्ड', hinglish: 'aapka health dashboard' },
  health_tracker: { en: 'your health tracker', hi: 'आपका हेल्थ ट्रैकर', hinglish: 'aapka health tracker' },
  elder_health_tracker: { en: 'health tracker', hi: 'हेल्थ ट्रैकर', hinglish: 'health tracker' },
  find_caregivers: { en: 'Find Caregivers', hi: 'केयरगिवर खोजें', hinglish: 'Find Caregivers' },
  wearable_metric: { en: 'your health history', hi: 'आपकी हेल्थ हिस्ट्री', hinglish: 'aapki health history' },
  activity: { en: 'your activity', hi: 'आपकी गतिविधि', hinglish: 'aapki activity' },
  games: { en: 'the games', hi: 'गेम्स', hinglish: 'games' },
  emergency_contacts: { en: 'your emergency contacts', hi: 'आपातकालीन संपर्क', hinglish: 'emergency contacts' },
  care_team: { en: 'your care team', hi: 'आपकी केयर टीम', hinglish: 'aapki care team' },
  family: { en: 'family', hi: 'परिवार', hinglish: 'family' },
  communication: { en: 'family calls and chat', hi: 'परिवार कॉल और चैट', hinglish: 'family calls aur chat' },
  chat: { en: 'the chat', hi: 'चैट', hinglish: 'chat' },
  profile: { en: 'your profile', hi: 'आपकी प्रोफाइल', hinglish: 'aapki profile' },
  edit_profile: { en: 'edit profile', hi: 'प्रोफाइल बदलें', hinglish: 'edit profile' },
  settings: { en: 'settings', hi: 'सेटिंग्स', hinglish: 'settings' },
  voice: { en: 'the voice assistant', hi: 'आवाज़ सहायक', hinglish: 'voice assistant' },
  alerts: { en: 'alerts', hi: 'अलर्ट', hinglish: 'alerts' },
  notifications: { en: 'notifications', hi: 'सूचनाएँ', hinglish: 'notifications' },
  elder_health: { en: 'health dashboard', hi: 'हेल्थ डैशबोर्ड', hinglish: 'health dashboard' },
  elder_safety: { en: 'medicine safety', hi: 'दवा सुरक्षा', hinglish: 'medicine safety' },
  elder_care_team: { en: 'care team', hi: 'केयर टीम', hinglish: 'care team' },
  prescription: { en: 'the prescription', hi: 'पर्चा', hinglish: 'prescription' },
};
export const screenLabel = (key: string, s: SpeechStyle) => SCREEN_LABELS[key]?.[s] ?? SCREEN_LABELS.home?.[s] ?? key;

const NOT_MEDICAL_EN = 'I can’t judge what a reading means for your health — if you feel unwell or a reading worries you, please contact your doctor.';
const NOT_MEDICAL_HI = 'मैं यह नहीं बता सकता कि किसी रीडिंग का आपकी सेहत के लिए क्या मतलब है — तबीयत ठीक न लगे तो कृपया अपने डॉक्टर से संपर्क करें।';
const NOT_MEDICAL_HINGLISH = 'Main yeh nahi bata sakta ki reading ka aapki sehat ke liye kya matlab hai — tabiyat theek na lage toh apne doctor se baat kijiye.';

const EN: Phrases = {
  unknown: () => "Sorry, I didn't understand that. You can ask about your medicines, your health, games, or say 'open' and a screen name. Say 'what can you do' for more.",
  capabilities: (role) =>
    role === 'CAREGIVER'
      ? "I can give you a summary of your linked elders, tell you who missed a dose, read unresolved safety alerts, open an elder's health dashboard, call or message them in the app, and open any screen. Just ask."
      : "I can read today's medicines, tell you what you missed, mark a dose as taken after you confirm, tell you your steps, sleep and heart rate, start a game, open any screen, and call or message your family in the app. Say 'help' if it's an emergency.",
  ok: () => 'Okay.',
  cancelled: () => "Okay, I've cancelled that. Nothing was changed.",
  nothingToRepeat: () => "I haven't said anything yet.",
  sayYesOrNo: (q) => `Sorry, please say yes or no. ${q}`,
  notDoneUnclear: () => "I wasn't sure, so I haven't done it. You can ask again any time.",
  didntGetOption: (q) => `Sorry, I didn't catch which one. ${q}`,
  notForYourAccount: () => "That isn't available for your account.",
  sos: () => "I'm opening the emergency screen so you can confirm you need help.",
  emergencyRedFlag: () =>
    'This could be a medical emergency. Call 112 now (or 108 for an ambulance), or go to the nearest hospital. Press the SOS button to alert your family. If too much medicine may have been taken, do not take any more, and keep the medicine strips or bottles to show the doctor.',
  caregiverEmergency: () => 'If someone is in danger, call 112 now. Opening the alerts screen.',

  noMedicines: () => "You don't have any medicines set up right now.",
  medsTodayCount: (n) => `You have ${n} ${n === 1 ? 'medicine' : 'medicines'} scheduled today. Shall I read the details?`,
  medsTodayNone: () => "You don't have any medicines scheduled for today.",
  medsDetails: (lines) => lines.map((l) => `${l.name} ${l.dosage} at ${l.time}, ${l.status}`).join('. ') + '.',
  takenToday: (taken, total) =>
    total === 0
      ? "You don't have any medicines scheduled for today."
      : taken >= total
        ? `Yes, you've taken all ${total} of your medicines today. Well done!`
        : `You've taken ${taken} out of ${total} medicines today. ${total - taken} still left.`,
  missedToday: (names) => `Today you missed ${list(names, 'and')}. A missed dose can't be marked any more — if you're unsure what to do, please ask your doctor or pharmacist.`,
  noneMissed: () => "You haven't missed any doses today.",
  nextDose: (l, tomorrow) => `Your next medicine is ${l.name} ${l.dosage} at ${l.time}${tomorrow ? ' tomorrow' : ''}.`,
  noUpcoming: () => "You don't have any more medicines scheduled today or tomorrow.",
  confirmDose: (l, status) => (status === 'TAKEN' ? `Should I mark ${l.name} ${l.dosage}, due at ${l.time}, as taken?` : `Should I mark ${l.name} ${l.dosage}, due at ${l.time}, as skipped?`),
  whichDose: (labels) => `Which one: ${or(labels, 'or')}?`,
  doseDone: (name, status) => (status === 'TAKEN' ? `Done. ${name} is marked as taken.` : `Done. ${name} is marked as skipped.`),
  doseTooEarly: (name, time) => `It's too early for ${name}. You can mark it from 15 minutes before ${time}.`,
  noDoseDue: () => "There's no dose due right now, so there's nothing to mark.",
  doseNotRecorded: (reason) => `I couldn't record that. ${reason}`,
  safetyNote: () => 'Please also check the medicine safety screen — there is something to review.',
  caregiverCannotMarkDose: () => 'Only the elder can confirm their own doses.',
  whichMedicine: (names) => `Which medicine would you like to know about: ${or(names, 'or')}?`,
  refuseMedicineChange: () =>
    "I can't start, stop or change any medicine or dose. Please talk to your doctor before changing anything, and keep following your prescription until then.",
  aiUnavailable: () => "I'm unable to look up that information right now. Please try again.",
  sideEffectFailed: () => "I couldn't save that right now. Please tell a family member or your doctor how you feel. If it gets worse, call 112.",
  openingPrescription: (name) => `Opening the prescription for ${name}.`,
  reminderChangeConfirm: (name) => `I can't change reminder times by voice, but I can open ${name} so you can change them. Shall I open it?`,
  openingReminderSettings: () => 'Opening settings, where you can change your notification preferences.',

  demoPrefix: () => 'This is demo data, not a real reading. ',
  stepsDay: (n, y) =>
    n === null
      ? `I don't have step data for ${y ? 'yesterday' : 'today'} from your connected device.`
      : `You walked ${num(n)} steps ${y ? 'yesterday' : 'so far today'}.`,
  sleepLastNight: (m) => (m === null ? "I don't have last night's sleep from your connected device." : `Last night you slept about ${hm(m, 'en')}.`),
  heartRate: (bpm, at, range) =>
    bpm === null
      ? "I don't have any heart rate readings from your connected device."
      : `Your latest heart rate reading was ${Math.round(bpm)} bpm${at ? `, measured at ${at}` : ''}.${range ? ` Today your readings ranged from ${range.min} to ${range.max} bpm.` : ''} ${NOT_MEDICAL_EN}`,
  healthSummary: (steps, sleep, bpm, taken, total) =>
    [
      total ? `You've taken ${taken} of ${total} medicines today.` : 'No medicines are scheduled today.',
      steps === null ? 'No step data yet today.' : `${num(steps)} steps so far.`,
      sleep === null ? 'No sleep data for last night.' : `About ${hm(sleep, 'en')} of sleep last night.`,
      bpm === null ? 'No heart rate readings.' : `Latest heart rate ${Math.round(bpm)} bpm.`,
    ].join(' ') + (bpm !== null ? ` ${NOT_MEDICAL_EN}` : ''),
  vital: (kind, value, when) =>
    value ? `Your last recorded ${VITAL_NAMES[kind].en} is ${value}, on ${when}. ${NOT_MEDICAL_EN}` : `There is no recent ${VITAL_NAMES[kind].en} reading in your health tracker.`,
  bookings: (n, next) =>
    next ? `You have ${n} upcoming caregiver ${n === 1 ? 'visit' : 'visits'}. The next is ${next.service} with ${next.name}${next.elder ? ` for ${next.elder}` : ''} on ${next.when}.` : "There are no upcoming caregiver visits. Say 'find a caregiver' to look for one.",
  bookingChange: () => 'Opening your booking. You can change or cancel it there. I have not changed anything.',
  bookingsFailed: () => "I can't read the bookings right now. Please try again later.",
  healthReadFailed: () => "I can't read your health data right now. Please try again later.",

  activity: (a, t) => `You've been active ${a} out of the last ${t} days.`,
  gameResults: (count, last) =>
    count === 0 ? "You haven't played any games in the last week." : `You played ${count} ${count === 1 ? 'game' : 'games'} this week.${last ? ` Your last one was ${last.name}, with a score of ${last.score}.` : ''}`,
  openingGame: (name) => `Starting ${name}. Have fun!`,
  openingGames: () => 'Opening the games.',
  gameInstructions: (g) =>
    ({
      MEMORY_MATCH: 'Memory Match: cards are face down. Turn over two at a time and try to find matching pairs. Remember where each picture is.',
      PATTERN_RECOGNITION: 'Pattern Recognition: look at the row of shapes and pick the one that comes next in the pattern.',
      ATTENTION_EXERCISE: 'Attention Exercise: tap the target as soon as you see it, and ignore everything else.',
      SEQUENCE_RECALL: 'Sequence Recall: watch the tiles light up, then tap them in the same order.',
    })[g],
  gameInstructionsGeneral: () => 'There are four games: Memory Match, Pattern Recognition, Attention Exercise and Sequence Recall. Ask "how to play" and a game name to hear its rules.',

  opening: (label) => `Opening ${label}.`,
  goingBack: () => 'Going back.',
  goingHome: () => 'Going home.',
  screenNotAvailable: () => "That screen isn't available for your account.",

  languageConfirm: (lang) => (lang === 'hi' ? 'Should I switch the app to Hindi?' : 'Should I switch the app to English?'),
  languageChanged: (lang) => (lang === 'hi' ? 'ऐप अब हिन्दी में है।' : 'The app is now in English.'),

  callAppConfirm: (name, media) => `Should I start ${media === 'VIDEO' ? 'a video call' : 'a call'} with ${name} in the app?`,
  callAppOfflineConfirm: (name, media) => `${name} isn't online in the app right now. Should I still try ${media === 'VIDEO' ? 'a video call' : 'a call'}? They'll see a missed call if they can't answer.`,
  callPhoneConfirm: (name) => `Should I phone ${name}?`,
  callingApp: (name, media) => `${media === 'VIDEO' ? 'Video calling' : 'Calling'} ${name}.`,
  callingPhone: (name) => `Calling ${name} now.`,
  noContact: (target) => `I couldn't find "${target}" among your family or emergency contacts.`,
  noEmergencyContact: () => "You don't have an emergency contact yet. You can add one from the emergency contacts screen.",
  whichContact: (names) => `Who do you mean: ${or(names, 'or')}?`,
  noFamilyLinked: () => "You don't have any linked family members yet.",
  messageAskBody: (name) => `What should the message to ${name} say?`,
  messageConfirm: (name, body) => `Should I send "${body}" to ${name}?`,
  messageSent: (name) => `Message sent to ${name}.`,
  messageHelpHint: () => "If this is an emergency, say 'emergency' to open the SOS screen.",
  openingChat: (name) => (name ? `Opening your chat with ${name}.` : 'Opening family calls and chat.'),
  answeringCall: () => 'Answering the call.',
  rejectingCall: () => 'Declining the call.',
  endingCall: () => 'Ending the call.',

  noElders: () => "You don't have any linked elders yet.",
  elderSummary: (rows) =>
    rows
      .map(
        (r) =>
          `${r.name}: ${r.total ? `${r.taken} of ${r.total} medicines taken today` : 'no medicines scheduled today'}${r.missed.length ? `, ${r.missed.length} missed` : ''}${r.openConcerns ? `, ${r.openConcerns} open safety ${r.openConcerns === 1 ? 'alert' : 'alerts'}` : ''}${r.emergency ? ', and an active SOS alert' : ''}.`,
      )
      .join(' '),
  missedByElder: (rows) => {
    const m = rows.filter((r) => r.missed.length);
    return m.length ? m.map((r) => `${r.name} missed ${list(r.missed, 'and')} today.`).join(' ') : 'Nobody has missed a dose today.';
  },
  safetyAlerts: (rows) => {
    const m = rows.filter((r) => r.openConcerns);
    return m.length
      ? m.map((r) => `${r.name} has ${r.openConcerns} unresolved safety ${r.openConcerns === 1 ? 'alert' : 'alerts'}: ${r.concernTitles.join('; ')}.`).join(' ')
      : 'There are no unresolved medicine safety alerts.';
  },
  adherenceToday: (rows) => rows.map((r) => (r.total ? `${r.name} has taken ${r.taken} of ${r.total} medicines today.` : `${r.name} has no medicines scheduled today.`)).join(' '),
  whichElder: (names) => `Which elder: ${or(names, 'or')}?`,
  openingElder: (name, label) => `Opening ${name}'s ${label}.`,
};

const HI: Phrases = {
  unknown: () => "माफ़ कीजिए, मैं समझ नहीं पाया। आप अपनी दवाइयों, सेहत या गेम के बारे में पूछ सकते हैं, या 'खोलो' के साथ किसी स्क्रीन का नाम बोलें।",
  capabilities: (role) =>
    role === 'CAREGIVER'
      ? 'मैं आपके जुड़े बुज़ुर्गों का सारांश, किसकी दवा छूटी, सुरक्षा अलर्ट बता सकता हूँ, उनका हेल्थ डैशबोर्ड खोल सकता हूँ, और ऐप में कॉल या मैसेज कर सकता हूँ।'
      : 'मैं आज की दवाइयाँ बता सकता हूँ, छूटी दवा बता सकता हूँ, पुष्टि के बाद दवा ली हुई मार्क कर सकता हूँ, कदम, नींद और धड़कन बता सकता हूँ, गेम शुरू कर सकता हूँ, कोई भी स्क्रीन खोल सकता हूँ, और परिवार को कॉल या मैसेज कर सकता हूँ।',
  ok: () => 'ठीक है।',
  cancelled: () => 'ठीक है, मैंने रद्द कर दिया। कुछ भी नहीं बदला गया।',
  nothingToRepeat: () => 'मैंने अभी तक कुछ नहीं कहा है।',
  sayYesOrNo: (q) => `कृपया हाँ या नहीं कहें। ${q}`,
  notDoneUnclear: () => 'मुझे साफ़ समझ नहीं आया, इसलिए मैंने कुछ नहीं किया। आप फिर से कह सकते हैं।',
  didntGetOption: (q) => `माफ़ कीजिए, समझ नहीं आया कौन सा। ${q}`,
  notForYourAccount: () => 'यह आपके खाते के लिए उपलब्ध नहीं है।',
  sos: () => 'मैं आपातकालीन स्क्रीन खोल रहा हूँ ताकि आप पुष्टि कर सकें।',
  emergencyRedFlag: () =>
    'यह मेडिकल इमरजेंसी हो सकती है। अभी 112 पर कॉल करें (एम्बुलेंस के लिए 108), या नज़दीकी अस्पताल जाएँ। परिवार को बताने के लिए SOS बटन दबाएँ। अगर ज़्यादा दवा ली गई हो, तो और न लें और दवा की पत्ती या बोतल डॉक्टर को दिखाने के लिए रखें।',
  caregiverEmergency: () => 'अगर कोई ख़तरे में है, तो अभी 112 पर कॉल करें। अलर्ट स्क्रीन खोल रहा हूँ।',

  noMedicines: () => 'अभी आपकी कोई दवा सेट नहीं है।',
  medsTodayCount: (n) => `आज आपकी ${n} दवाइयाँ निर्धारित हैं। क्या मैं उनकी जानकारी बताऊँ?`,
  medsTodayNone: () => 'आज आपके लिए कोई दवा निर्धारित नहीं है।',
  medsDetails: (lines) => lines.map((l) => `${l.name} ${l.dosage}, ${l.time}, ${l.status}`).join('। ') + '।',
  takenToday: (taken, total) =>
    total === 0 ? 'आज आपके लिए कोई दवा निर्धारित नहीं है।' : taken >= total ? `हाँ, आपने आज अपनी सभी ${total} दवाइयाँ ले ली हैं।` : `आपने आज ${total} में से ${taken} दवाइयाँ ली हैं। ${total - taken} बाकी हैं।`,
  missedToday: (names) => `आज आपकी ${list(names, 'और')} छूट गई। छूटी दवा अब मार्क नहीं हो सकती — क्या करें यह पता न हो तो डॉक्टर या फार्मासिस्ट से पूछें।`,
  noneMissed: () => 'आज आपकी कोई दवा नहीं छूटी है।',
  nextDose: (l, tomorrow) => `आपकी अगली दवा ${l.name} ${l.dosage} है, ${tomorrow ? 'कल ' : ''}${l.time}।`,
  noUpcoming: () => 'आज और कल के लिए कोई और दवा निर्धारित नहीं है।',
  confirmDose: (l, status) => `क्या मैं ${l.name} ${l.dosage} (${l.time}) को ${status === 'TAKEN' ? 'ली हुई' : 'छोड़ी हुई'} मार्क करूँ?`,
  whichDose: (labels) => `कौन सी: ${or(labels, 'या')}?`,
  doseDone: (name, status) => `हो गया। ${name} ${status === 'TAKEN' ? 'ली हुई' : 'छोड़ी हुई'} मार्क हो गई है।`,
  doseTooEarly: (name, time) => `${name} के लिए अभी जल्दी है। आप इसे ${time} से 15 मिनट पहले से मार्क कर सकते हैं।`,
  noDoseDue: () => 'अभी कोई दवा लेने का समय नहीं है, इसलिए मार्क करने को कुछ नहीं है।',
  doseNotRecorded: (reason) => `मैं इसे दर्ज नहीं कर सका। ${reason}`,
  safetyNote: () => 'कृपया दवा सुरक्षा स्क्रीन भी देखें — वहाँ कुछ देखने लायक है।',
  caregiverCannotMarkDose: () => 'दवा ली है, यह सिर्फ़ बुज़ुर्ग खुद मार्क कर सकते हैं।',
  whichMedicine: (names) => `आप किस दवा के बारे में जानना चाहेंगे: ${or(names, 'या')}?`,
  refuseMedicineChange: () => 'मैं कोई दवा या उसकी मात्रा शुरू, बंद या बदल नहीं सकता। कुछ भी बदलने से पहले डॉक्टर से बात करें, और तब तक पर्चे के अनुसार ही दवा लें।',
  aiUnavailable: () => 'मैं अभी यह जानकारी नहीं ढूँढ पा रहा हूँ। कृपया फिर से कोशिश करें।',
  sideEffectFailed: () => 'मैं अभी इसे सहेज नहीं सका। कृपया परिवार या डॉक्टर को बताएँ कि आप कैसा महसूस कर रहे हैं। तबीयत बिगड़े तो 112 पर कॉल करें।',
  openingPrescription: (name) => `${name} का पर्चा खोल रहा हूँ।`,
  reminderChangeConfirm: (name) => `मैं आवाज़ से रिमाइंडर का समय नहीं बदल सकता, लेकिन ${name} खोल सकता हूँ ताकि आप बदल सकें। खोलूँ?`,
  openingReminderSettings: () => 'सेटिंग्स खोल रहा हूँ, जहाँ आप सूचनाएँ बदल सकते हैं।',

  demoPrefix: () => 'यह डेमो डेटा है, असली रीडिंग नहीं। ',
  stepsDay: (n, y) => (n === null ? `आपके डिवाइस से ${y ? 'कल' : 'आज'} के कदमों का डेटा नहीं मिला है।` : `${y ? 'कल' : 'आज अब तक'} आप ${num(n)} कदम चले।`),
  sleepLastNight: (m) => (m === null ? 'आपके डिवाइस से कल रात की नींद का डेटा नहीं मिला है।' : `कल रात आप लगभग ${hm(m, 'hi')} सोए।`),
  heartRate: (bpm, at, range) =>
    bpm === null
      ? 'आपके डिवाइस से दिल की धड़कन की कोई रीडिंग नहीं मिली है।'
      : `आपकी दिल की धड़कन की आखिरी रीडिंग ${Math.round(bpm)} bpm थी${at ? `, ${at}` : ''}।${range ? ` आज रीडिंग ${range.min} से ${range.max} bpm के बीच रहीं।` : ''} ${NOT_MEDICAL_HI}`,
  healthSummary: (steps, sleep, bpm, taken, total) =>
    [
      total ? `आज आपने ${total} में से ${taken} दवाइयाँ ली हैं।` : 'आज कोई दवा निर्धारित नहीं है।',
      steps === null ? 'आज के कदमों का डेटा नहीं है।' : `अब तक ${num(steps)} कदम।`,
      sleep === null ? 'कल रात की नींद का डेटा नहीं है।' : `कल रात लगभग ${hm(sleep, 'hi')} नींद।`,
      bpm === null ? 'धड़कन की कोई रीडिंग नहीं।' : `आखिरी धड़कन ${Math.round(bpm)} bpm।`,
    ].join(' ') + (bpm !== null ? ` ${NOT_MEDICAL_HI}` : ''),
  vital: (kind, value, when) =>
    value ? `आपका आख़िरी दर्ज ${VITAL_NAMES[kind].hi} ${value} है, ${when} का। ${NOT_MEDICAL_HI}` : `आपके हेल्थ ट्रैकर में ${VITAL_NAMES[kind].hi} की कोई हाल की रीडिंग नहीं है।`,
  bookings: (n, next) =>
    next ? `आपकी ${n} आने वाली केयरगिवर विज़िट ${n === 1 ? 'है' : 'हैं'}। अगली ${next.service}, ${next.name} के साथ${next.elder ? `, ${next.elder} के लिए` : ''}, ${next.when} है।` : "कोई आने वाली केयरगिवर विज़िट नहीं है। नई खोजने के लिए 'केयरगिवर ढूँढो' कहें।",
  bookingChange: () => 'आपकी बुकिंग खोल रहा हूँ। आप वहाँ उसे बदल या रद्द कर सकते हैं। मैंने कुछ नहीं बदला है।',
  bookingsFailed: () => 'मैं अभी बुकिंग नहीं पढ़ पा रहा हूँ। कृपया थोड़ी देर बाद कोशिश करें।',
  healthReadFailed: () => 'मैं अभी आपका स्वास्थ्य डेटा नहीं पढ़ पा रहा हूँ। कृपया थोड़ी देर बाद फिर से कोशिश करें।',

  activity: (a, t) => `पिछले ${t} दिनों में से ${a} दिन आप सक्रिय रहे।`,
  gameResults: (count, last) => (count === 0 ? 'आपने पिछले हफ्ते कोई गेम नहीं खेला।' : `इस हफ्ते आपने ${count} गेम खेले।${last ? ` आखिरी गेम ${last.name} था, स्कोर ${last.score}।` : ''}`),
  openingGame: (name) => `${name} शुरू कर रहा हूँ।`,
  openingGames: () => 'गेम्स खोल रहा हूँ।',
  gameInstructions: (g) =>
    ({
      MEMORY_MATCH: 'मेमोरी मैच: कार्ड उल्टे रखे हैं। एक बार में दो कार्ड पलटें और एक जैसी जोड़ियाँ ढूँढें।',
      PATTERN_RECOGNITION: 'पैटर्न पहचान: आकारों की पंक्ति देखें और बताएँ कि आगे कौन सा आएगा।',
      ATTENTION_EXERCISE: 'ध्यान अभ्यास: लक्ष्य दिखते ही उसे दबाएँ, बाकी सब को अनदेखा करें।',
      SEQUENCE_RECALL: 'क्रम याद करें: टाइलें जिस क्रम में चमकें, उसी क्रम में उन्हें दबाएँ।',
    })[g],
  gameInstructionsGeneral: () => 'चार गेम हैं: मेमोरी मैच, पैटर्न पहचान, ध्यान अभ्यास और क्रम याद करें। नियम सुनने के लिए "कैसे खेलें" और गेम का नाम बोलें।',

  opening: (label) => `${label} खोल रहा हूँ।`,
  goingBack: () => 'वापस जा रहा हूँ।',
  goingHome: () => 'होम पर जा रहा हूँ।',
  screenNotAvailable: () => 'यह स्क्रीन आपके खाते के लिए उपलब्ध नहीं है।',

  languageConfirm: (lang) => (lang === 'hi' ? 'क्या मैं ऐप को हिन्दी में कर दूँ?' : 'क्या मैं ऐप को अंग्रेज़ी में कर दूँ?'),
  languageChanged: (lang) => (lang === 'hi' ? 'ऐप अब हिन्दी में है।' : 'The app is now in English.'),

  callAppConfirm: (name, media) => `क्या मैं ऐप में ${name} को ${media === 'VIDEO' ? 'वीडियो कॉल' : 'कॉल'} करूँ?`,
  callAppOfflineConfirm: (name, media) => `${name} अभी ऐप में ऑनलाइन नहीं हैं। क्या फिर भी ${media === 'VIDEO' ? 'वीडियो कॉल' : 'कॉल'} करूँ? न उठा पाएँ तो उन्हें मिस्ड कॉल दिखेगी।`,
  callPhoneConfirm: (name) => `क्या मैं ${name} को फ़ोन करूँ?`,
  callingApp: (name, media) => `${name} को ${media === 'VIDEO' ? 'वीडियो कॉल' : 'कॉल'} कर रहा हूँ।`,
  callingPhone: (name) => `${name} को फ़ोन कर रहा हूँ।`,
  noContact: (target) => `मुझे आपके परिवार या आपातकालीन संपर्कों में "${target}" नहीं मिला।`,
  noEmergencyContact: () => 'आपका अभी कोई आपातकालीन संपर्क नहीं है। आप आपातकालीन संपर्क स्क्रीन से जोड़ सकते हैं।',
  whichContact: (names) => `आपका मतलब किससे है: ${or(names, 'या')}?`,
  noFamilyLinked: () => 'अभी आपके साथ परिवार का कोई सदस्य जुड़ा नहीं है।',
  messageAskBody: (name) => `${name} को क्या संदेश भेजना है?`,
  messageConfirm: (name, body) => `क्या मैं ${name} को "${body}" भेज दूँ?`,
  messageSent: (name) => `${name} को संदेश भेज दिया।`,
  messageHelpHint: () => "अगर यह इमरजेंसी है, तो SOS स्क्रीन खोलने के लिए 'इमरजेंसी' बोलें।",
  openingChat: (name) => (name ? `${name} के साथ चैट खोल रहा हूँ।` : 'परिवार कॉल और चैट खोल रहा हूँ।'),
  answeringCall: () => 'कॉल उठा रहा हूँ।',
  rejectingCall: () => 'कॉल मना कर रहा हूँ।',
  endingCall: () => 'कॉल काट रहा हूँ।',

  noElders: () => 'अभी आपके साथ कोई बुज़ुर्ग जुड़ा नहीं है।',
  elderSummary: (rows) =>
    rows
      .map(
        (r) =>
          `${r.name}: ${r.total ? `आज ${r.total} में से ${r.taken} दवाइयाँ ली गईं` : 'आज कोई दवा निर्धारित नहीं'}${r.missed.length ? `, ${r.missed.length} छूटी` : ''}${r.openConcerns ? `, ${r.openConcerns} सुरक्षा अलर्ट खुले` : ''}${r.emergency ? ', और एक SOS अलर्ट चालू है' : ''}।`,
      )
      .join(' '),
  missedByElder: (rows) => {
    const m = rows.filter((r) => r.missed.length);
    return m.length ? m.map((r) => `${r.name} की आज ${list(r.missed, 'और')} छूट गई।`).join(' ') : 'आज किसी की दवा नहीं छूटी।';
  },
  safetyAlerts: (rows) => {
    const m = rows.filter((r) => r.openConcerns);
    return m.length ? m.map((r) => `${r.name} के ${r.openConcerns} सुरक्षा अलर्ट खुले हैं: ${r.concernTitles.join('; ')}।`).join(' ') : 'कोई खुला दवा सुरक्षा अलर्ट नहीं है।';
  },
  adherenceToday: (rows) => rows.map((r) => (r.total ? `${r.name} ने आज ${r.total} में से ${r.taken} दवाइयाँ ली हैं।` : `${r.name} की आज कोई दवा निर्धारित नहीं है।`)).join(' '),
  whichElder: (names) => `कौन से बुज़ुर्ग: ${or(names, 'या')}?`,
  openingElder: (name, label) => `${name} का ${label} खोल रहा हूँ।`,
};

const HINGLISH: Phrases = {
  ...EN,
  unknown: () => "Maaf kijiye, main samajh nahi paaya. Aap medicines, health ya games ke baare mein pooch sakte hain, ya 'kholo' ke saath screen ka naam boliye.",
  capabilities: (role) =>
    role === 'CAREGIVER'
      ? 'Main aapke linked elders ki summary, kiski medicine miss hui, safety alerts bata sakta hoon, unka health dashboard khol sakta hoon, aur app mein call ya message kar sakta hoon.'
      : 'Main aaj ki medicines bata sakta hoon, miss hui dose bata sakta hoon, confirm karne ke baad dose taken mark kar sakta hoon, steps, neend aur heart rate bata sakta hoon, game shuru kar sakta hoon, koi bhi screen khol sakta hoon, aur family ko call ya message kar sakta hoon.',
  ok: () => 'Theek hai.',
  cancelled: () => 'Theek hai, maine cancel kar diya. Kuch bhi change nahi hua.',
  nothingToRepeat: () => 'Maine abhi tak kuch nahi kaha hai.',
  sayYesOrNo: (q) => `Please haan ya nahi boliye. ${q}`,
  notDoneUnclear: () => 'Mujhe saaf samajh nahi aaya, isliye maine kuch nahi kiya. Aap phir se keh sakte hain.',
  didntGetOption: (q) => `Maaf kijiye, samajh nahi aaya kaunsa. ${q}`,
  notForYourAccount: () => 'Yeh aapke account ke liye available nahi hai.',
  sos: () => 'Main emergency screen khol raha hoon taaki aap confirm kar sakein.',
  caregiverEmergency: () => 'Agar koi khatre mein hai, toh abhi 112 par call kijiye. Alerts screen khol raha hoon.',
  noMedicines: () => 'Abhi aapki koi medicine set nahi hai.',
  medsTodayCount: (n) => `Aaj aapki ${n} ${n === 1 ? 'medicine' : 'medicines'} scheduled ${n === 1 ? 'hai' : 'hain'}. Kya main unki details bataun?`,
  medsTodayNone: () => 'Aaj aapke liye koi medicine scheduled nahi hai.',
  medsDetails: (lines) => lines.map((l) => `${l.name} ${l.dosage}, ${l.time}, ${l.status}`).join('. ') + '.',
  takenToday: (taken, total) =>
    total === 0 ? 'Aaj aapke liye koi medicine scheduled nahi hai.' : taken >= total ? `Haan, aapne aaj apni saari ${total} medicines le li hain.` : `Aapne aaj ${total} mein se ${taken} medicines li hain. ${total - taken} baaki hain.`,
  missedToday: (names) => `Aaj aapki ${list(names, 'aur')} miss ho gayi. Miss hui dose ab mark nahi ho sakti — kya karna hai yeh pata na ho toh doctor ya pharmacist se poochiye.`,
  noneMissed: () => 'Aaj aapki koi dose miss nahi hui hai.',
  nextDose: (l, tomorrow) => `Aapki agli medicine ${l.name} ${l.dosage} hai, ${tomorrow ? 'kal ' : ''}${l.time} par.`,
  noUpcoming: () => 'Aaj aur kal ke liye koi aur medicine scheduled nahi hai.',
  confirmDose: (l, status) => `Kya main ${l.name} ${l.dosage} (${l.time}) ko ${status === 'TAKEN' ? 'taken' : 'skipped'} mark kar doon?`,
  whichDose: (labels) => `Kaunsi: ${or(labels, 'ya')}?`,
  doseDone: (name, status) => `Ho gaya. ${name} ${status === 'TAKEN' ? 'taken' : 'skipped'} mark ho gayi hai.`,
  doseTooEarly: (name, time) => `${name} ke liye abhi jaldi hai. Aap ise ${time} se 15 minute pehle se mark kar sakte hain.`,
  noDoseDue: () => 'Abhi koi dose due nahi hai, isliye mark karne ko kuch nahi hai.',
  doseNotRecorded: (reason) => `Main ise record nahi kar paaya. ${reason}`,
  safetyNote: () => 'Medicine safety screen bhi dekh lijiye — wahan kuch review karna hai.',
  caregiverCannotMarkDose: () => 'Dose taken sirf elder khud mark kar sakte hain.',
  whichMedicine: (names) => `Aap kaunsi medicine ke baare mein jaanna chahenge: ${or(names, 'ya')}?`,
  refuseMedicineChange: () => 'Main koi medicine ya dose shuru, band ya change nahi kar sakta. Kuch bhi badalne se pehle doctor se baat kijiye, aur tab tak prescription ke hisaab se hi medicine lijiye.',
  aiUnavailable: () => 'Main abhi yeh jaankari nahi dhoondh paa raha hoon. Please phir se try kijiye.',
  openingPrescription: (name) => `${name} ka prescription khol raha hoon.`,
  reminderChangeConfirm: (name) => `Main voice se reminder time nahi badal sakta, lekin ${name} khol sakta hoon taaki aap badal sakein. Khol doon?`,
  openingReminderSettings: () => 'Settings khol raha hoon, jahan aap notifications badal sakte hain.',
  demoPrefix: () => 'Yeh demo data hai, asli reading nahi. ',
  stepsDay: (n, y) => (n === null ? `Aapke device se ${y ? 'kal' : 'aaj'} ka step data nahi mila hai.` : `Aapne ${y ? 'kal' : 'aaj ab tak'} ${num(n)} steps complete kiye${y ? ' the' : ' hain'}.`),
  sleepLastNight: (m) => (m === null ? 'Aapke device se kal raat ki neend ka data nahi mila hai.' : `Kal raat aap lagbhag ${hm(m, 'hinglish')} soye.`),
  heartRate: (bpm, at, range) =>
    bpm === null
      ? 'Aapke device se heart rate ki koi reading nahi mili hai.'
      : `Aapki latest heart rate reading ${Math.round(bpm)} bpm thi${at ? `, ${at} par` : ''}.${range ? ` Aaj readings ${range.min} se ${range.max} bpm ke beech rahi.` : ''} ${NOT_MEDICAL_HINGLISH}`,
  healthSummary: (steps, sleep, bpm, taken, total) =>
    [
      total ? `Aaj aapne ${total} mein se ${taken} medicines li hain.` : 'Aaj koi medicine scheduled nahi hai.',
      steps === null ? 'Aaj ka step data nahi hai.' : `Ab tak ${num(steps)} steps.`,
      sleep === null ? 'Kal raat ki neend ka data nahi hai.' : `Kal raat lagbhag ${hm(sleep, 'hinglish')} neend.`,
      bpm === null ? 'Heart rate ki koi reading nahi.' : `Latest heart rate ${Math.round(bpm)} bpm.`,
    ].join(' ') + (bpm !== null ? ` ${NOT_MEDICAL_HINGLISH}` : ''),
  vital: (kind, value, when) =>
    value ? `Aapka last recorded ${VITAL_NAMES[kind].hinglish} ${value} hai, ${when} ka. ${NOT_MEDICAL_HINGLISH}` : `Aapke health tracker mein ${VITAL_NAMES[kind].hinglish} ki koi recent reading nahi hai.`,
  bookings: (n, next) =>
    next ? `Aapki ${n} upcoming caregiver visit ${n === 1 ? 'hai' : 'hain'}. Agli ${next.service}, ${next.name} ke saath${next.elder ? `, ${next.elder} ke liye` : ''}, ${next.when} ko hai.` : "Koi upcoming caregiver visit nahi hai. Nayi dhoondne ke liye 'caregiver dhoondo' boliye.",
  bookingChange: () => 'Aapki booking khol raha hoon. Aap wahan use badal ya cancel kar sakte hain. Maine kuch nahi badla hai.',
  bookingsFailed: () => 'Main abhi bookings nahi padh pa raha hoon. Thodi der baad try kijiye.',
  healthReadFailed: () => 'Main abhi aapka health data nahi padh paa raha hoon. Thodi der baad try kijiye.',
  activity: (a, t) => `Pichhle ${t} dinon mein se ${a} din aap active rahe.`,
  gameResults: (count, last) => (count === 0 ? 'Aapne pichhle hafte koi game nahi khela.' : `Is hafte aapne ${count} games khele.${last ? ` Aakhri game ${last.name} tha, score ${last.score}.` : ''}`),
  openingGame: (name) => `${name} shuru kar raha hoon. Enjoy kijiye!`,
  openingGames: () => 'Games khol raha hoon.',
  opening: (label) => `${label} khol raha hoon.`,
  goingBack: () => 'Wapas ja raha hoon.',
  goingHome: () => 'Home par ja raha hoon.',
  screenNotAvailable: () => 'Yeh screen aapke account ke liye available nahi hai.',
  languageConfirm: (lang) => (lang === 'hi' ? 'Kya main app ko Hindi mein kar doon?' : 'Kya main app ko English mein kar doon?'),
  callAppConfirm: (name, media) => `Kya main app mein ${name} ko ${media === 'VIDEO' ? 'video call' : 'call'} karoon?`,
  callAppOfflineConfirm: (name, media) => `${name} abhi app mein online nahi hain. Kya phir bhi ${media === 'VIDEO' ? 'video call' : 'call'} karoon? Na utha paayein toh unhe missed call dikhegi.`,
  callPhoneConfirm: (name) => `Kya main ${name} ko phone karoon?`,
  callingApp: (name, media) => `${name} ko ${media === 'VIDEO' ? 'video call' : 'call'} kar raha hoon.`,
  callingPhone: (name) => `${name} ko phone kar raha hoon.`,
  noContact: (target) => `Mujhe aapki family ya emergency contacts mein "${target}" nahi mila.`,
  noEmergencyContact: () => 'Aapka abhi koi emergency contact nahi hai. Aap emergency contacts screen se add kar sakte hain.',
  whichContact: (names) => `Aapka matlab kisse hai: ${or(names, 'ya')}?`,
  noFamilyLinked: () => 'Abhi aapke saath family ka koi member linked nahi hai.',
  messageAskBody: (name) => `${name} ko kya message bhejna hai?`,
  messageConfirm: (name, body) => `Kya main ${name} ko "${body}" bhej doon?`,
  messageSent: (name) => `${name} ko message bhej diya.`,
  messageHelpHint: () => "Agar yeh emergency hai, toh SOS screen kholne ke liye 'emergency' boliye.",
  openingChat: (name) => (name ? `${name} ke saath chat khol raha hoon.` : 'Family calls aur chat khol raha hoon.'),
  answeringCall: () => 'Call utha raha hoon.',
  rejectingCall: () => 'Call reject kar raha hoon.',
  endingCall: () => 'Call kaat raha hoon.',
  noElders: () => 'Abhi aapke saath koi elder linked nahi hai.',
  elderSummary: (rows) =>
    rows
      .map(
        (r) =>
          `${r.name}: ${r.total ? `aaj ${r.total} mein se ${r.taken} medicines li gayi` : 'aaj koi medicine scheduled nahi'}${r.missed.length ? `, ${r.missed.length} miss hui` : ''}${r.openConcerns ? `, ${r.openConcerns} safety alert khule` : ''}${r.emergency ? ', aur ek SOS alert active hai' : ''}.`,
      )
      .join(' '),
  missedByElder: (rows) => {
    const m = rows.filter((r) => r.missed.length);
    return m.length ? m.map((r) => `${r.name} ki aaj ${list(r.missed, 'aur')} miss hui.`).join(' ') : 'Aaj kisi ki dose miss nahi hui.';
  },
  safetyAlerts: (rows) => {
    const m = rows.filter((r) => r.openConcerns);
    return m.length ? m.map((r) => `${r.name} ke ${r.openConcerns} safety alerts khule hain: ${r.concernTitles.join('; ')}.`).join(' ') : 'Koi khula medicine safety alert nahi hai.';
  },
  adherenceToday: (rows) => rows.map((r) => (r.total ? `${r.name} ne aaj ${r.total} mein se ${r.taken} medicines li hain.` : `${r.name} ki aaj koi medicine scheduled nahi hai.`)).join(' '),
  whichElder: (names) => `Kaunse elder: ${or(names, 'ya')}?`,
  openingElder: (name, label) => `${name} ka ${label} khol raha hoon.`,
};

export function phrasesFor(style: SpeechStyle): Phrases {
  return style === 'hi' ? HI : style === 'hinglish' ? HINGLISH : EN;
}

export function doseStatusWord(status: string, style: SpeechStyle): string {
  const map: Record<string, Record<SpeechStyle, string>> = {
    TAKEN: { en: 'taken', hi: 'ली गई', hinglish: 'le li' },
    SKIPPED: { en: 'skipped', hi: 'छोड़ी गई', hinglish: 'skip ki' },
    MISSED: { en: 'missed', hi: 'छूट गई', hinglish: 'miss hui' },
    SCHEDULED: { en: 'not taken yet', hi: 'अभी बाकी', hinglish: 'abhi baaki' },
    REMINDED: { en: 'not taken yet', hi: 'अभी बाकी', hinglish: 'abhi baaki' },
  };
  return map[status]?.[style] ?? status.toLowerCase();
}
