import type { HealthSummary } from './healthSummary';

/**
 * Deterministic voice answers about the elder's own synced wearable data (no LLM). They only
 * repeat recorded values with their measurement time, say plainly when data is missing, and never
 * judge a reading as normal or safe — vitals always come with a "contact your doctor if you feel
 * unwell" line instead of a diagnosis.
 */

const NOT_MEDICAL = 'I can’t judge what a reading means for your health — if you feel unwell or a reading worries you, please contact your doctor.';

function time(iso: string, now: Date): string {
  const d = new Date(iso);
  const fmt = new Intl.DateTimeFormat('en-IN', { timeZone: process.env.APP_TIMEZONE || 'Asia/Kolkata', hour: 'numeric', minute: '2-digit' });
  const sameDay = d.toDateString() === now.toDateString();
  return sameDay ? `at ${fmt.format(d)}` : `on ${new Intl.DateTimeFormat('en-IN', { timeZone: process.env.APP_TIMEZONE || 'Asia/Kolkata', day: 'numeric', month: 'short' }).format(d)} ${fmt.format(d)}`;
}

function hm(minutes: number): string {
  const h = Math.floor(minutes / 60);
  const m = Math.round(minutes % 60);
  return h ? `${h} hour${h === 1 ? '' : 's'}${m ? ` ${m} minutes` : ''}` : `${m} minutes`;
}

export function healthVoiceAnswer(transcript: string, s: HealthSummary & { demoMode?: boolean }, now: Date, language = 'en'): string {
  if (language === 'hi') return healthVoiceAnswerHi(transcript, s, now);
  const t = transcript.toLowerCase();
  const prefix = s.demoMode ? 'This is demo data, not a real reading. ' : '';

  if (/sleep/.test(t)) {
    if (/week/.test(t)) {
      const nights = s.daily.map((d) => d.sleepMinutes);
      const thisWeek = nights.slice(-7).filter((n): n is number => n !== null);
      const lastWeek = nights.slice(-14, -7).filter((n): n is number => n !== null);
      if (!thisWeek.length) return `${prefix}I don't have sleep data for this week from your connected device.`;
      const avg = (xs: number[]) => xs.reduce((a, b) => a + b, 0) / xs.length;
      const base = `${prefix}This week you slept about ${hm(avg(thisWeek))} a night on average`;
      return lastWeek.length ? `${base}, compared with ${hm(avg(lastWeek))} the week before.` : `${base}.`;
    }
    if (!s.lastSleep) return `${prefix}I don't have last night's sleep from your connected device.`;
    return `${prefix}Last night you slept about ${hm(s.lastSleep.totalMinutes)}, waking up ${time(s.lastSleep.end, now)}.`;
  }

  if (/heart|pulse/.test(t)) {
    const hr = s.latest.HEART_RATE;
    if (!hr) return `${prefix}I don't have any heart rate readings from your connected device.`;
    const today = s.heartRateToday ? ` Today your readings ranged from ${s.heartRateToday.min} to ${s.heartRateToday.max} bpm.` : '';
    return `${prefix}Your latest heart rate reading was ${Math.round(hr.value)} bpm, measured ${time(hr.measuredAt, now)}.${today} ${NOT_MEDICAL}`;
  }

  if (s.today.steps === null) return `${prefix}I don't have step data for today from your connected device yet.`;
  const synced = s.latest.STEPS ? ` (as of ${time(s.latest.STEPS.measuredAt, now).replace(/^at /, '')})` : '';
  return `${prefix}You've walked ${Math.round(s.today.steps).toLocaleString('en-IN')} steps today${synced}.`;
}

// --- Hindi (Phase 15). Same facts and the same "no medical judgement" rule as English. ---

const NOT_MEDICAL_HI = 'मैं यह नहीं बता सकता कि किसी रीडिंग का आपकी सेहत के लिए क्या मतलब है — अगर आपकी तबीयत ठीक न लगे या कोई रीडिंग चिंता की लगे, तो कृपया अपने डॉक्टर से संपर्क करें।';

function timeHi(iso: string, now: Date): string {
  const tz = process.env.APP_TIMEZONE || 'Asia/Kolkata';
  const d = new Date(iso);
  const clock = new Intl.DateTimeFormat('hi-IN', { timeZone: tz, hour: 'numeric', minute: '2-digit', hourCycle: 'h23' }).format(d);
  if (d.toDateString() === now.toDateString()) return `आज ${clock} बजे`;
  return `${new Intl.DateTimeFormat('hi-IN', { timeZone: tz, day: 'numeric', month: 'long' }).format(d)} को ${clock} बजे`;
}

function hmHi(minutes: number): string {
  const h = Math.floor(minutes / 60);
  const m = Math.round(minutes % 60);
  return h ? `${h} घंटे${m ? ` ${m} मिनट` : ''}` : `${m} मिनट`;
}

function healthVoiceAnswerHi(transcript: string, s: HealthSummary & { demoMode?: boolean }, now: Date): string {
  const t = transcript.toLowerCase();
  const prefix = s.demoMode ? 'यह डेमो डेटा है, असली रीडिंग नहीं। ' : '';

  if (/sleep|नींद|सोया|सोई/.test(t)) {
    if (/week|हफ्ते|हफ़्ते|सप्ताह/.test(t)) {
      const nights = s.daily.map((d) => d.sleepMinutes);
      const thisWeek = nights.slice(-7).filter((n): n is number => n !== null);
      const lastWeek = nights.slice(-14, -7).filter((n): n is number => n !== null);
      if (!thisWeek.length) return `${prefix}आपके जुड़े डिवाइस से इस हफ्ते की नींद का डेटा नहीं मिला है।`;
      const avg = (xs: number[]) => xs.reduce((a, b) => a + b, 0) / xs.length;
      const base = `${prefix}इस हफ्ते आप औसतन हर रात लगभग ${hmHi(avg(thisWeek))} सोए`;
      return lastWeek.length ? `${base}, पिछले हफ्ते यह ${hmHi(avg(lastWeek))} था।` : `${base}।`;
    }
    if (!s.lastSleep) return `${prefix}आपके जुड़े डिवाइस से कल रात की नींद का डेटा नहीं मिला है।`;
    return `${prefix}कल रात आप लगभग ${hmHi(s.lastSleep.totalMinutes)} सोए, और ${timeHi(s.lastSleep.end, now)} उठे।`;
  }

  if (/heart|pulse|धड़कन|धडकन|नब्ज|हार्ट|पल्स/.test(t)) {
    const hr = s.latest.HEART_RATE;
    if (!hr) return `${prefix}आपके जुड़े डिवाइस से दिल की धड़कन की कोई रीडिंग नहीं मिली है।`;
    const today = s.heartRateToday ? ` आज आपकी रीडिंग ${s.heartRateToday.min} से ${s.heartRateToday.max} bpm के बीच रहीं।` : '';
    return `${prefix}आपकी दिल की धड़कन की आखिरी रीडिंग ${Math.round(hr.value)} bpm थी, जो ${timeHi(hr.measuredAt, now)} ली गई।${today} ${NOT_MEDICAL_HI}`;
  }

  if (s.today.steps === null) return `${prefix}आपके जुड़े डिवाइस से आज के कदमों का डेटा अभी नहीं मिला है।`;
  return `${prefix}आज आप ${Math.round(s.today.steps).toLocaleString('en-IN')} कदम चले हैं।`;
}
