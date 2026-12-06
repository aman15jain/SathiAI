// A real WebRTC video call between two separate Chrome processes, signalled by the Sathi
// Socket.IO gateway and using exactly the ICE config GET /api/communication/ice-servers hands
// out. Run it with WEBRTC_FORCE_RELAY=true to prove media flows through your TURN server:
//
//   npm i --no-save puppeteer-core            # once; uses your installed Chrome, downloads nothing
//   npm run turn:call-test                    # against http://localhost:4000 and the demo accounts
//   node scripts/turn-call-test.mjs --base https://api.example.org --chrome /usr/bin/google-chrome
//
// Camera and microphone are synthetic (an animated canvas and a tone), so no devices are needed.
// PASS needs decoded video frames and audio in BOTH directions; with relay forced it also needs
// the selected candidate pair to be a TURN relay. Ends the call afterwards. Test accounts only.
const args = process.argv.slice(2);
const flag = (name, fallback) => {
  const i = args.indexOf(name);
  return i >= 0 ? args[i + 1] : (process.env[name.slice(2).toUpperCase().replace(/-/g, '_')] ?? fallback);
};

let puppeteer;
try {
  puppeteer = (await import('puppeteer-core')).default;
} catch {
  console.error('puppeteer-core is not installed. Run: npm i --no-save puppeteer-core');
  process.exit(2);
}

const BASE = flag('--base', 'http://localhost:4000').replace(/\/$/, '');
const CHROME =
  flag('--chrome') ??
  {
    win32: 'C:/Program Files/Google/Chrome/Application/chrome.exe',
    darwin: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  }[process.platform] ??
  '/usr/bin/google-chrome';
const CALLER = [flag('--caller-email', 'demo.caregiver@sathi.local'), flag('--caller-password', 'DemoCare2026')];
const CALLEE = [flag('--callee-email', 'demo.elder@sathi.local'), flag('--callee-password', 'DemoElder2026')];

async function login(email, password) {
  const r = await fetch(`${BASE}/api/auth/login`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ email, password }) });
  const j = await r.json();
  if (!r.ok) throw new Error(`login ${email} failed: HTTP ${r.status}`);
  const ice = await (await fetch(`${BASE}/api/communication/ice-servers`, { headers: { authorization: `Bearer ${j.accessToken}` } })).json();
  return { token: j.accessToken, id: j.user.id, iceServers: ice.iceServers, policy: ice.iceTransportPolicy };
}

// Runs inside each browser: socket + RTCPeerConnection with a synthetic camera (canvas) and mic (oscillator).
async function pageSide({ base, token, iceServers, policy, role, peerId }) {
  await new Promise((res, rej) => {
    const s = document.createElement('script');
    s.src = `${base}/socket.io/socket.io.js`;
    s.onload = res;
    s.onerror = rej;
    document.head.appendChild(s);
  });
  const log = (window.__log = []);
  const socket = io(base, { auth: { token }, transports: ['websocket'] });
  await new Promise((r) => socket.once('connect', r));
  const emit = (ev, p) => new Promise((r) => socket.emit(ev, p, r));

  const canvas = Object.assign(document.createElement('canvas'), { width: 320, height: 240 });
  const ctx = canvas.getContext('2d');
  let f = 0;
  setInterval(() => {
    ctx.fillStyle = `hsl(${(f++ * 7) % 360},70%,50%)`;
    ctx.fillRect(0, 0, 320, 240);
    ctx.fillStyle = '#fff';
    ctx.fillText(`${role} frame ${f}`, 20, 120);
  }, 33);
  const ac = new AudioContext();
  const osc = ac.createOscillator();
  const dest = ac.createMediaStreamDestination();
  osc.connect(dest);
  osc.start();
  const stream = new MediaStream([...canvas.captureStream(30).getVideoTracks(), ...dest.stream.getAudioTracks()]);

  const pc = new RTCPeerConnection({ iceServers, iceTransportPolicy: policy });
  window.__pc = pc;
  stream.getTracks().forEach((t) => pc.addTrack(t, stream));
  let callId = null;
  const pending = [];
  pc.onicecandidate = (e) => {
    if (!e.candidate) return;
    log.push(`local candidate: ${e.candidate.type}`);
    if (callId) emit('call:signal', { callId, kind: 'ice', payload: e.candidate.toJSON() });
    else pending.push(e.candidate.toJSON());
  };
  pc.onconnectionstatechange = () => log.push(`connection: ${pc.connectionState}`);

  socket.on('call:signal', async ({ kind, payload }) => {
    if (kind === 'offer') {
      await pc.setRemoteDescription(payload);
      const answer = await pc.createAnswer();
      await pc.setLocalDescription(answer);
      await emit('call:signal', { callId, kind: 'answer', payload: { type: answer.type, sdp: answer.sdp } });
    } else if (kind === 'answer') {
      await pc.setRemoteDescription(payload);
    } else if (kind === 'ice') {
      await pc.addIceCandidate(payload).catch((e) => log.push(`ice error ${e}`));
    }
  });
  const flush = () => pending.splice(0).forEach((c) => emit('call:signal', { callId, kind: 'ice', payload: c }));

  if (role === 'callee') {
    socket.on('call:incoming', async ({ call, caller }) => {
      callId = call.id;
      log.push(`ringing: ${call.media} call from ${caller.name}`);
      const ack = await emit('call:accept', { callId });
      log.push(`accepted: ${ack.ok}`);
      flush();
    });
  } else {
    socket.on('call:accepted', async () => {
      const offer = await pc.createOffer();
      await pc.setLocalDescription(offer);
      await emit('call:signal', { callId, kind: 'offer', payload: { type: offer.type, sdp: offer.sdp } });
      flush();
    });
    const ack = await emit('call:start', { calleeId: peerId, media: 'VIDEO' });
    callId = ack.call?.id;
    log.push(`call:start ok=${ack.ok} available=${ack.available}`);
  }
  window.__end = () => emit('call:end', { callId });
  window.__stats = async () => {
    const out = { inboundVideoFrames: 0, inboundAudioBytes: 0, pair: null };
    const stats = await pc.getStats();
    stats.forEach((s) => {
      if (s.type === 'inbound-rtp' && s.kind === 'video') out.inboundVideoFrames = s.framesDecoded ?? 0;
      if (s.type === 'inbound-rtp' && s.kind === 'audio') out.inboundAudioBytes = s.bytesReceived ?? 0;
      if (s.type === 'candidate-pair' && s.state === 'succeeded' && s.nominated) {
        const l = stats.get(s.localCandidateId);
        const r = stats.get(s.remoteCandidateId);
        out.pair = `${l?.candidateType}/${l?.protocol} <-> ${r?.candidateType}`;
      }
    });
    return out;
  };
}

const elder = await login(...CALLEE);
const caregiver = await login(...CALLER);
const relayForced = elder.policy === 'relay';
console.log(`ICE policy from server: ${elder.policy ?? 'all'}; servers: ${JSON.stringify(elder.iceServers.map((s) => s.urls))}`);
if (!relayForced) console.log('Note: WEBRTC_FORCE_RELAY is off, so this proves the call works but not that TURN is used.');

const launch = () => puppeteer.launch({ executablePath: CHROME, headless: true, args: ['--autoplay-policy=no-user-gesture-required'] });
const [b1, b2] = await Promise.all([launch(), launch()]);
let failed = false;
try {
  const [pe, pc] = await Promise.all([b1.newPage(), b2.newPage()]);
  await Promise.all([pe.goto(`${BASE}/health`), pc.goto(`${BASE}/health`)]);
  await pe.evaluate(pageSide, { base: BASE, token: elder.token, iceServers: elder.iceServers, policy: elder.policy, role: 'callee', peerId: caregiver.id });
  await pc.evaluate(pageSide, { base: BASE, token: caregiver.token, iceServers: caregiver.iceServers, policy: caregiver.policy, role: 'caller', peerId: elder.id });

  const connected = async (p) => p.waitForFunction(() => window.__pc && window.__pc.connectionState === 'connected', { timeout: 20000 });
  await Promise.all([connected(pe), connected(pc)]);
  await new Promise((r) => setTimeout(r, 4000));
  const [se, sc] = await Promise.all([pe.evaluate(() => window.__stats()), pc.evaluate(() => window.__stats())]);
  console.log('callee log:', (await pe.evaluate(() => window.__log)).filter((l) => !l.startsWith('local candidate')).join(' | '));
  console.log('caller log:', (await pc.evaluate(() => window.__log)).filter((l) => !l.startsWith('local candidate')).join(' | '));
  console.log('local candidate types (callee):', [...new Set((await pe.evaluate(() => window.__log)).filter((l) => l.startsWith('local candidate')))].join(', '));
  console.log('callee received:', se);
  console.log('caller received:', sc);
  const ok = (s) => s.inboundVideoFrames > 30 && s.inboundAudioBytes > 1000 && (!relayForced || /^relay/.test(s.pair ?? ''));
  failed = !(ok(se) && ok(sc));
  await pc.evaluate(() => window.__end());
  const where = relayForced ? 'through the TURN relay' : '(direct or relayed, whichever ICE chose)';
  console.log(failed ? `FAIL: media did not flow ${where} in both directions` : `PASS: two-way video+audio flowed ${where}`);
} catch (e) {
  failed = true;
  console.error('FAIL:', e.message);
} finally {
  await Promise.all([b1.close(), b2.close()]);
}
process.exit(failed ? 1 : 0);
