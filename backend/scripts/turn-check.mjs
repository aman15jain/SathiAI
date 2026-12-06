// Checks that the configured TURN server really hands out relays, using exactly the kind of
// credentials the app receives from GET /api/communication/ice-servers.
//
//   npm run turn:check                          # reads WEBRTC_TURN_* from backend/.env
//   node scripts/turn-check.mjs --env .env.demo
//   node scripts/turn-check.mjs --url turn:turn.example.org:3478
//
// It sends a STUN Binding request (your public address) and a TURN Allocate request over UDP
// (RFC 5389 / RFC 5766), prints the relay address the server granted, then releases it.
// Secrets are never printed.
import { createHash, createHmac, randomBytes } from 'node:crypto';
import dgram from 'node:dgram';
import { readFileSync } from 'node:fs';
import { lookup } from 'node:dns/promises';
import dotenv from 'dotenv';

const args = process.argv.slice(2);
const flag = (name) => {
  const i = args.indexOf(name);
  return i >= 0 ? args[i + 1] : undefined;
};
const envFile = flag('--env') ?? '.env';
let fileEnv = {};
try {
  fileEnv = dotenv.parse(readFileSync(envFile));
} catch {
  // No env file: rely on the process environment and flags.
}
const cfg = (k) => process.env[k] ?? fileEnv[k] ?? '';

const turnUrl =
  flag('--url') ??
  cfg('WEBRTC_TURN_URLS')
    .split(',')
    .map((s) => s.trim())
    .find((u) => /^turn:/.test(u) && !/transport=tcp/.test(u));
if (!turnUrl) {
  console.error('No turn: URL. Set WEBRTC_TURN_URLS (or pass --url turn:host:3478).');
  process.exit(2);
}
const m = /^turn:\[?([^\]?]+?)\]?(?::(\d+))?(?:\?.*)?$/.exec(turnUrl);
if (!m) {
  console.error(`Cannot parse ${turnUrl}`);
  process.exit(2);
}
const host = m[1];
const port = Number(m[2] ?? 3478);

// Same scheme as src/modules/communication/iceServers.ts.
let username;
let password;
if (cfg('WEBRTC_TURN_SECRET')) {
  username = `${Math.floor(Date.now() / 1000) + 600}:turn-check`;
  password = createHmac('sha1', cfg('WEBRTC_TURN_SECRET')).update(username).digest('base64');
} else if (cfg('WEBRTC_TURN_USERNAME') && cfg('WEBRTC_TURN_CREDENTIAL')) {
  username = cfg('WEBRTC_TURN_USERNAME');
  password = cfg('WEBRTC_TURN_CREDENTIAL');
} else {
  console.error('No TURN credentials: set WEBRTC_TURN_SECRET, or WEBRTC_TURN_USERNAME and WEBRTC_TURN_CREDENTIAL.');
  process.exit(2);
}

const COOKIE = 0x2112a442;
const T = { BINDING: 0x0001, ALLOCATE: 0x0003, REFRESH: 0x0004 };
const A = {
  USERNAME: 0x0006,
  MESSAGE_INTEGRITY: 0x0008,
  ERROR_CODE: 0x0009,
  LIFETIME: 0x000d,
  REALM: 0x0014,
  NONCE: 0x0015,
  XOR_RELAYED_ADDRESS: 0x0016,
  REQUESTED_TRANSPORT: 0x0019,
  XOR_MAPPED_ADDRESS: 0x0020,
};

function attr(type, value) {
  const pad = (4 - (value.length % 4)) % 4;
  const b = Buffer.alloc(4 + value.length + pad);
  b.writeUInt16BE(type, 0);
  b.writeUInt16BE(value.length, 2);
  value.copy(b, 4);
  return b;
}

function message(type, attrs, key) {
  const txid = randomBytes(12);
  let body = Buffer.concat(attrs);
  const header = (len) => {
    const h = Buffer.alloc(20);
    h.writeUInt16BE(type, 0);
    h.writeUInt16BE(len, 2);
    h.writeUInt32BE(COOKIE, 4);
    txid.copy(h, 8);
    return h;
  };
  if (key) {
    // MESSAGE-INTEGRITY covers the message with the length already counting the attribute.
    const mac = createHmac('sha1', key).update(Buffer.concat([header(body.length + 24), body])).digest();
    body = Buffer.concat([body, attr(A.MESSAGE_INTEGRITY, mac)]);
  }
  return { txid, buf: Buffer.concat([header(body.length), body]) };
}

function parse(buf) {
  const type = buf.readUInt16BE(0);
  const len = buf.readUInt16BE(2);
  const attrs = new Map();
  for (let o = 20; o + 4 <= 20 + len; ) {
    const t = buf.readUInt16BE(o);
    const l = buf.readUInt16BE(o + 2);
    attrs.set(t, buf.subarray(o + 4, o + 4 + l));
    o += 4 + l + ((4 - (l % 4)) % 4);
  }
  return { type, txid: buf.subarray(8, 20), attrs };
}

function xorAddress(v) {
  if (!v || v[1] !== 0x01) return v ? '(IPv6 address)' : null;
  const p = v.readUInt16BE(2) ^ (COOKIE >>> 16);
  const ip = (v.readUInt32BE(4) ^ COOKIE) >>> 0;
  return `${ip >>> 24}.${(ip >> 16) & 255}.${(ip >> 8) & 255}.${ip & 255}:${p}`;
}

const sock = dgram.createSocket('udp4');
const address = (await lookup(host, { family: 4 })).address;
function send(msg) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      sock.off('message', onMsg);
      reject(new Error(`no answer from ${host}:${port} within 3s (firewall? wrong port? server down?)`));
    }, 3000);
    function onMsg(buf) {
      const r = parse(buf);
      if (!r.txid.equals(msg.txid)) return;
      clearTimeout(timer);
      sock.off('message', onMsg);
      resolve(r);
    }
    sock.on('message', onMsg);
    sock.send(msg.buf, port, address);
  });
}
const errorText = (r) => {
  const e = r.attrs.get(A.ERROR_CODE);
  return e ? `${e[2] * 100 + e[3]} ${e.subarray(4).toString()}` : 'unknown error';
};

let ok = false;
try {
  console.log(`TURN server: ${host}:${port} (UDP)`);
  const binding = await send(message(T.BINDING, []));
  console.log(`PASS  STUN binding: your public address is ${xorAddress(binding.attrs.get(A.XOR_MAPPED_ADDRESS))}`);

  const transport = attr(A.REQUESTED_TRANSPORT, Buffer.from([17, 0, 0, 0]));
  const challenge = await send(message(T.ALLOCATE, [transport]));
  const realm = challenge.attrs.get(A.REALM);
  const nonce = challenge.attrs.get(A.NONCE);
  if (challenge.type !== 0x0113 || !realm || !nonce) throw new Error(`unexpected reply to an unauthenticated Allocate: ${errorText(challenge)}`);

  const key = createHash('md5').update(`${username}:${realm.toString()}:${password}`).digest();
  const auth = [attr(A.USERNAME, Buffer.from(username)), attr(A.REALM, realm), attr(A.NONCE, nonce)];
  const alloc = await send(message(T.ALLOCATE, [transport, ...auth], key));
  if (alloc.type !== 0x0103) {
    throw new Error(`TURN Allocate refused: ${errorText(alloc)} (401 = the backend's WEBRTC_TURN_SECRET does not match coturn's static-auth-secret)`);
  }
  console.log(`PASS  TURN allocate (realm "${realm}"): relay address ${xorAddress(alloc.attrs.get(A.XOR_RELAYED_ADDRESS))}`);
  ok = true;

  const lifetime = Buffer.alloc(4);
  await send(message(T.REFRESH, [attr(A.LIFETIME, lifetime), ...auth], key)).catch(() => undefined);
  console.log('      (relay released)');
  console.log('\nThe TURN server works with the credentials the app will receive.');
  console.log('Next: set WEBRTC_FORCE_RELAY=true and call between two devices (docs/communication.md).');
} catch (err) {
  console.error(`FAIL  ${err instanceof Error ? err.message : err}`);
} finally {
  sock.close();
}
process.exit(ok ? 0 : 1);
