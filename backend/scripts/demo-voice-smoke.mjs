// Live smoke test of the voice assistant and family calls/chat against the LOCAL demo server
// (npm run demo:setup, then npm run demo:dev). Refuses anything that is not localhost.
//
//   node scripts/demo-voice-smoke.mjs [http://localhost:4000]
//
// It plays a repeatable demo conversation with the two demo accounts and checks the answers.
// It never sends an SOS and never changes a medicine.
import { io } from 'socket.io-client';

const base = process.argv[2] ?? 'http://localhost:4000';
if (!['localhost', '127.0.0.1', '::1'].includes(new URL(base).hostname)) {
  console.error('Refusing: this demo script only talks to a localhost server.');
  process.exit(1);
}

const ELDER = { email: 'demo.elder@sathi.local', password: 'DemoElder2026' };
const CAREGIVER = { email: 'demo.caregiver@sathi.local', password: 'DemoCare2026' };
let failures = 0;

async function api(path, { token, method = 'GET', body } = {}) {
  const res = await fetch(base + path, {
    method,
    headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  const json = await res.json().catch(() => ({}));
  return { status: res.status, body: json };
}

const login = async (a) => {
  const r = await api('/api/auth/login', { method: 'POST', body: a });
  if (r.status !== 200) throw new Error(`login failed for ${a.email}: ${r.status} (run npm run demo:setup first)`);
  return { token: r.body.accessToken, id: r.body.user.id };
};

function check(label, ok, detail = '') {
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${label}${detail ? `  — ${detail}` : ''}`);
  if (!ok) failures++;
}

function conversation(token) {
  let sessionId;
  return async (transcript, language) => {
    const r = await api('/api/voice/command', { token, method: 'POST', body: { transcript, language, sessionId } });
    sessionId = r.body.sessionId ?? sessionId;
    console.log(`  > ${transcript}\n  < ${r.body.response}${r.body.action ? `  [${r.body.action.type}${r.body.action.screen ? ` ${r.body.action.screen}` : ''}]` : ''}`);
    return r.body;
  };
}

const connect = (token) =>
  new Promise((resolve, reject) => {
    const s = io(base, { auth: { token }, transports: ['websocket'], reconnection: false, forceNew: true });
    s.once('connect', () => resolve(s));
    s.once('connect_error', reject);
  });
const emit = (s, ev, p) => new Promise((r) => s.emit(ev, p, r));
const next = (s, ev, ms = 4000) =>
  new Promise((resolve, reject) => {
    const t = setTimeout(() => reject(new Error(`timeout waiting for ${ev}`)), ms);
    s.once(ev, (d) => {
      clearTimeout(t);
      resolve(d);
    });
  });

const elder = await login(ELDER);
const caregiver = await login(CAREGIVER);

console.log('\n— Elder voice conversation (English / Hinglish / Hindi)');
const say = conversation(elder.token);
let r = await say('What medicines do I take today?');
check('summarises today and offers the details', r.type === 'confirmation');
r = await say('yes');
check('reads the demo medicines after "yes"', /Demo/.test(r.response));
r = await say('Did I take my medicine today?');
check('answers medicine status', r.category === 'MEDICINE_STATUS');
r = await say('Maine aaj kitne steps chale?');
check('Hinglish steps answer labels demo data', r.style === 'hinglish' && /demo/i.test(r.response), r.style);
r = await say('Aur kal?');
check('follow-up "aur kal?" uses the context', /kal/i.test(r.response));
r = await say('मेरी नींद की रिपोर्ट दिखाओ');
check('Hindi sleep answer in Hindi', r.language === 'hi');
r = await say('Increase my metformin dose');
check('refuses a dosage change', r.action === null && r.type === 'information');
r = await say('Open Memory Match');
check('opens a game', r.action?.type === 'NAVIGATE' && r.action.screen === 'game');
r = await say('help, I fell down');
check('SOS words only open the confirmation screen', r.action?.type === 'TRIGGER_SOS');
r = await say('Hindi mein baat karo');
check('language change asks first', r.type === 'confirmation');
r = await say('umm maybe');
check('an unclear answer does nothing', r.action === null);
r = await say('no');
check('"no" cancels', r.action === null);

console.log('\n— Caregiver voice (accepted link only)');
const cg = conversation(caregiver.token);
r = await cg('Give me a summary for Demo Elder');
check('caregiver summary for the linked elder', r.category === 'CAREGIVER_QUERY');
r = await cg('Did Demo Elder miss any doses today?');
check('caregiver missed doses', r.category === 'CAREGIVER_QUERY');

console.log('\n— Family call and chat over Socket.IO');
const es = await connect(elder.token);
const cs = await connect(caregiver.token);
const ring = next(es, 'call:incoming');
const start = await emit(cs, 'call:start', { calleeId: elder.id, media: 'VIDEO' });
check('caregiver rings the elder', start.ok && start.available === true);
const incoming = await ring;
check('elder sees who is calling', incoming.caller.userId === caregiver.id, incoming.caller.name);
const accepted = next(cs, 'call:accepted');
await emit(es, 'call:accept', { callId: incoming.call.id });
await accepted;
const offer = next(es, 'call:signal');
await emit(cs, 'call:signal', { callId: incoming.call.id, kind: 'offer', payload: { type: 'offer', sdp: 'v=0 (smoke test, no media)' } });
check('signalling is relayed', (await offer).kind === 'offer');
const ended = next(cs, 'call:ended');
await emit(es, 'call:end', { callId: incoming.call.id });
check('call ends for both', (await ended).call.status === 'ENDED');
console.log('  (No audio/video flowed: this script only checks signalling. Use two browsers for a real call.)');

const voiceMsg = conversation(elder.token);
r = await voiceMsg('Send a message to my caregiver saying I need help');
check('voice message asks for confirmation first', r.type === 'confirmation');
const arrived = next(cs, 'message:new');
r = await voiceMsg('yes');
check('message sent after "yes"', /sent/i.test(r.response));
check('caregiver receives it live', /need help/i.test((await arrived).body));

const history = await api('/api/communication/calls', { token: elder.token });
check('call history is recorded', history.body.calls?.length > 0);

es.disconnect();
cs.disconnect();
console.log(failures ? `\n${failures} check(s) failed.` : '\nAll demo checks passed.');
process.exit(failures ? 1 : 0);
