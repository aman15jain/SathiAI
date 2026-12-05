import { createServer, type Server as HttpServer } from 'node:http';
import type { AddressInfo } from 'node:net';
import request from 'supertest';
import { io as connect, type Socket } from 'socket.io-client';
import { afterEach, describe, expect, it } from 'vitest';
import { attachCommunicationGateway } from '../src/modules/communication/communication.gateway';
import { CommunicationService } from '../src/modules/communication/communication.service';
import { NotificationsService } from '../src/modules/notifications/notifications.service';
import { buildTestApp, testJwtConfig } from './helpers/buildTestApp';

const elder = { email: 'elder@example.com', password: 'correct-horse-1', role: 'ELDER', fullName: 'Grandma Rose' };
const caregiver = { email: 'caregiver@example.com', password: 'correct-horse-2', role: 'CAREGIVER', fullName: 'Alex' };
const stranger = { email: 'stranger@example.com', password: 'correct-horse-3', role: 'CAREGIVER', fullName: 'Sam' };

type Ack = { ok: boolean; status?: number; error?: string; [k: string]: unknown };
const cleanups: (() => Promise<void> | void)[] = [];
afterEach(async () => {
  while (cleanups.length) await cleanups.pop()!();
});

async function start(opts: { ringTimeoutMs?: number; reconnectGraceMs?: number } = {}) {
  const t = buildTestApp();
  const e = await request(t.app).post('/api/auth/register').send(elder);
  const c = await request(t.app).post('/api/auth/register').send(caregiver);
  const s = await request(t.app).post('/api/auth/register').send(stranger);
  const invite = await request(t.app).post('/api/family/links').set('Authorization', `Bearer ${c.body.accessToken}`).send({ email: elder.email });
  await request(t.app).patch(`/api/family/links/${invite.body.link.id}/accept`).set('Authorization', `Bearer ${e.body.accessToken}`).send();

  const service = new CommunicationService({
    repo: t.communication,
    family: t.family,
    notifications: new NotificationsService(t.notifications),
    ringTimeoutMs: opts.ringTimeoutMs ?? 5_000,
    reconnectGraceMs: opts.reconnectGraceMs ?? 5_000,
  });
  const http: HttpServer = createServer();
  const io = attachCommunicationGateway(http, service, testJwtConfig.accessSecret, []);
  await new Promise<void>((resolve) => http.listen(0, '127.0.0.1', resolve));
  const url = `http://127.0.0.1:${(http.address() as AddressInfo).port}`;
  cleanups.push(async () => {
    await io.close();
    await new Promise((r) => http.close(r));
  });

  const client = async (token: string): Promise<Socket> => {
    const socket = connect(url, { auth: { token }, transports: ['websocket'], reconnection: false, forceNew: true });
    cleanups.push(() => void socket.disconnect());
    await new Promise<void>((resolve, reject) => {
      socket.once('connect', () => resolve());
      socket.once('connect_error', reject);
    });
    return socket;
  };
  return {
    ...t,
    service,
    url,
    client,
    elderId: e.body.user.id as string,
    caregiverId: c.body.user.id as string,
    elderToken: e.body.accessToken as string,
    caregiverToken: c.body.accessToken as string,
    strangerToken: s.body.accessToken as string,
  };
}

const emit = (s: Socket, event: string, payload: unknown) => new Promise<Ack>((resolve) => s.emit(event, payload, resolve));
const next = <T = Record<string, unknown>>(s: Socket, event: string, ms = 3000) =>
  new Promise<T>((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`timed out waiting for ${event}`)), ms);
    s.once(event, (p: T) => {
      clearTimeout(timer);
      resolve(p);
    });
  });
const wait = (ms: number) => new Promise((r) => setTimeout(r, ms));
/** Connects without waiting, so an event sent right after connecting isn't missed. */
const connectAgain = (url: string, token: string) => {
  const socket = connect(url, { auth: { token }, transports: ['websocket'], reconnection: false, forceNew: true });
  cleanups.push(() => void socket.disconnect());
  return socket;
};

describe('communication gateway (Socket.IO)', () => {
  it('rejects connections without a valid token', async () => {
    const { url } = await start();
    const socket = connect(url, { auth: { token: 'nope' }, transports: ['websocket'], reconnection: false, forceNew: true });
    cleanups.push(() => void socket.disconnect());
    const err = await new Promise<Error>((resolve) => socket.once('connect_error', resolve));
    expect(err.message).toBe('UNAUTHORIZED');
  });

  it('rings, connects, relays signalling and ends a video call between linked users', async () => {
    const t = await start();
    const elderSocket = await t.client(t.elderToken);
    const caregiverSocket = await t.client(t.caregiverToken);

    const incoming = next<{ call: { id: string; media: string }; caller: { userId: string; name: string } }>(elderSocket, 'call:incoming');
    const started = await emit(caregiverSocket, 'call:start', { calleeId: t.elderId, media: 'VIDEO' });
    expect(started).toMatchObject({ ok: true, available: true, call: { status: 'RINGING', media: 'VIDEO' } });
    const ring = await incoming;
    expect(ring.caller).toEqual({ userId: t.caregiverId, name: 'Alex' });
    const callId = ring.call.id;

    const accepted = next(caregiverSocket, 'call:accepted');
    expect(await emit(elderSocket, 'call:accept', { callId })).toMatchObject({ ok: true, call: { status: 'ONGOING' } });
    await accepted;

    const offer = next<{ kind: string; payload: unknown; from: string }>(elderSocket, 'call:signal');
    expect(await emit(caregiverSocket, 'call:signal', { callId, kind: 'offer', payload: { type: 'offer', sdp: 'v=0' } })).toEqual({ ok: true });
    expect(await offer).toEqual({ callId, kind: 'offer', payload: { type: 'offer', sdp: 'v=0' }, from: t.caregiverId });

    const endedForCaller = next<{ call: { status: string; durationSeconds: number } }>(caregiverSocket, 'call:ended');
    expect(await emit(elderSocket, 'call:end', { callId })).toMatchObject({ ok: true, call: { status: 'ENDED' } });
    expect((await endedForCaller).call.status).toBe('ENDED');

    const history = await request(t.app).get('/api/communication/calls').set('Authorization', `Bearer ${t.elderToken}`);
    expect(history.body.calls[0]).toMatchObject({ direction: 'INCOMING', otherName: 'Alex', status: 'ENDED', media: 'VIDEO', missed: false });
    // No recording exists anywhere: only metadata is stored.
    expect(Object.keys(t.communication.calls.get(callId)!).sort()).toEqual(['answeredAt', 'calleeId', 'callerId', 'createdAt', 'endReason', 'endedAt', 'id', 'media', 'status']);
  });

  it('declines a call and records it', async () => {
    const t = await start();
    const elderSocket = await t.client(t.elderToken);
    const caregiverSocket = await t.client(t.caregiverToken);
    const incoming = next<{ call: { id: string } }>(caregiverSocket, 'call:incoming');
    await emit(elderSocket, 'call:start', { calleeId: t.caregiverId, media: 'AUDIO' });
    const { call } = await incoming;
    const ended = next<{ call: { status: string } }>(elderSocket, 'call:ended');
    expect(await emit(caregiverSocket, 'call:reject', { callId: call.id })).toMatchObject({ ok: true, call: { status: 'REJECTED' } });
    expect((await ended).call.status).toBe('REJECTED');
  });

  it('records a missed call with a notification when nobody answers or the person is offline', async () => {
    const t = await start({ ringTimeoutMs: 150 });
    const caregiverSocket = await t.client(t.caregiverToken);

    const offline = await emit(caregiverSocket, 'call:start', { calleeId: t.elderId, media: 'AUDIO' });
    expect(offline).toMatchObject({ ok: true, available: false, call: { status: 'MISSED', endReason: 'UNAVAILABLE' } });

    const elderSocket = await t.client(t.elderToken);
    const missed = next(elderSocket, 'call:missed');
    await emit(caregiverSocket, 'call:start', { calleeId: t.elderId, media: 'AUDIO' });
    await missed;
    const calls = await request(t.app).get('/api/communication/calls').set('Authorization', `Bearer ${t.elderToken}`);
    expect(calls.body.calls.filter((c: { missed: boolean }) => c.missed)).toHaveLength(2);
    const notices = await t.notifications.listForUser(t.elderId, false);
    expect(notices.filter((n) => n.type === 'MISSED_CALL')).toHaveLength(2);
  });

  it('refuses calls, signals and messages from people without an ACCEPTED link', async () => {
    const t = await start();
    const elderSocket = await t.client(t.elderToken);
    const strangerSocket = await t.client(t.strangerToken);
    expect(await emit(strangerSocket, 'call:start', { calleeId: t.elderId, media: 'VIDEO' })).toMatchObject({ ok: false, status: 403 });
    expect(await emit(strangerSocket, 'message:send', { recipientId: t.elderId, body: 'hi' })).toMatchObject({ ok: false, status: 403 });

    // A stranger can't touch someone else's call either (404, so ids can't be probed).
    const caregiverSocket = await t.client(t.caregiverToken);
    const incoming = next<{ call: { id: string } }>(elderSocket, 'call:incoming');
    await emit(caregiverSocket, 'call:start', { calleeId: t.elderId, media: 'AUDIO' });
    const { call } = await incoming;
    expect(await emit(strangerSocket, 'call:accept', { callId: call.id })).toMatchObject({ ok: false, status: 404 });
    expect(await emit(strangerSocket, 'call:signal', { callId: call.id, kind: 'ice', payload: {} })).toMatchObject({ ok: false, status: 404 });
    expect(await emit(strangerSocket, 'call:start', { calleeId: 'not-a-uuid', media: 'VIDEO' })).toMatchObject({ ok: false, status: 400 });
  });

  it('delivers live messages and read receipts', async () => {
    const t = await start();
    const elderSocket = await t.client(t.elderToken);
    const caregiverSocket = await t.client(t.caregiverToken);
    const arrived = next<{ body: string; deliveredAt: string | null }>(caregiverSocket, 'message:new');
    const ack = await emit(elderSocket, 'message:send', { recipientId: t.caregiverId, body: 'Lunch done' });
    expect(ack).toMatchObject({ ok: true, message: { body: 'Lunch done' } });
    const msg = await arrived;
    expect(msg.deliveredAt).not.toBeNull();
    const receipt = next<{ by: string }>(elderSocket, 'message:read');
    await emit(caregiverSocket, 'message:read', { userId: t.elderId });
    expect((await receipt).by).toBe(t.caregiverId);
  });

  it('ends a call when a participant does not come back after a dropped connection, but resumes after a quick reconnect', async () => {
    const t = await start({ reconnectGraceMs: 300 });
    const elderSocket = await t.client(t.elderToken);
    const caregiverSocket = await t.client(t.caregiverToken);

    // Quick reconnect: the call survives and the app is told to resume it.
    let incoming = next<{ call: { id: string } }>(elderSocket, 'call:incoming');
    await emit(caregiverSocket, 'call:start', { calleeId: t.elderId, media: 'AUDIO' });
    let { call } = await incoming;
    await emit(elderSocket, 'call:accept', { callId: call.id });
    elderSocket.disconnect();
    await wait(50);
    const back = connectAgain(t.url, t.elderToken);
    const resume = await next<{ calls: { id: string; status: string }[] }>(back, 'call:resume');
    expect(resume.calls).toEqual([expect.objectContaining({ id: call.id, status: 'ONGOING' })]);
    await wait(400);
    expect(t.communication.calls.get(call.id)?.status).toBe('ONGOING');
    await emit(back, 'call:end', { callId: call.id });

    // No reconnect within the grace period: the call is ended as a failure for the other side.
    incoming = next<{ call: { id: string } }>(back, 'call:incoming');
    await emit(caregiverSocket, 'call:start', { calleeId: t.elderId, media: 'AUDIO' });
    ({ call } = await incoming);
    await emit(back, 'call:accept', { callId: call.id });
    const ended = next<{ call: { status: string; endReason: string } }>(caregiverSocket, 'call:ended', 3000);
    back.disconnect();
    expect((await ended).call).toMatchObject({ status: 'FAILED', endReason: 'CONNECTION_LOST' });
  });
});
