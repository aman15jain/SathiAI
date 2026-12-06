import request from 'supertest';
import type { Express } from 'express';
import { describe, expect, it } from 'vitest';
import { buildTestApp } from './helpers/buildTestApp';
import { iceServersFor, iceTransportPolicy } from '../src/modules/communication/iceServers';

const elder = { email: 'elder@example.com', password: 'correct-horse-1', role: 'ELDER', fullName: 'Grandma Rose' };
const caregiver = { email: 'caregiver@example.com', password: 'correct-horse-2', role: 'CAREGIVER', fullName: 'Alex' };
const stranger = { email: 'stranger@example.com', password: 'correct-horse-3', role: 'CAREGIVER', fullName: 'Sam' };

async function setup(app: Express) {
  const e = await request(app).post('/api/auth/register').send(elder);
  const c = await request(app).post('/api/auth/register').send(caregiver);
  const s = await request(app).post('/api/auth/register').send(stranger);
  const invite = await request(app).post('/api/family/links').set('Authorization', `Bearer ${c.body.accessToken}`).send({ email: elder.email });
  await request(app).patch(`/api/family/links/${invite.body.link.id}/accept`).set('Authorization', `Bearer ${e.body.accessToken}`).send();
  return {
    linkId: invite.body.link.id as string,
    elderId: e.body.user.id as string,
    caregiverId: c.body.user.id as string,
    strangerId: s.body.user.id as string,
    elderToken: e.body.accessToken as string,
    caregiverToken: c.body.accessToken as string,
    strangerToken: s.body.accessToken as string,
  };
}

const auth = (t: string) => ({ Authorization: `Bearer ${t}` });

describe('family communication REST API', () => {
  it('lists only ACCEPTED family links as contacts', async () => {
    const { app } = buildTestApp();
    const ids = await setup(app);
    const elderContacts = await request(app).get('/api/communication/contacts').set(auth(ids.elderToken));
    expect(elderContacts.status).toBe(200);
    expect(elderContacts.body.contacts).toEqual([{ userId: ids.caregiverId, name: 'Alex', role: 'CAREGIVER', online: false, unread: 0, lastMessage: null, photoUpdatedAt: null }]);
    const strangerContacts = await request(app).get('/api/communication/contacts').set(auth(ids.strangerToken));
    expect(strangerContacts.body.contacts).toEqual([]);
  });

  it('sends, lists, counts unread and marks messages read', async () => {
    const { app } = buildTestApp();
    const ids = await setup(app);
    const sent = await request(app).post('/api/communication/messages').set(auth(ids.elderToken)).send({ recipientId: ids.caregiverId, body: '  Hello Alex  ' });
    expect(sent.status).toBe(201);
    expect(sent.body.message).toMatchObject({ senderId: ids.elderId, recipientId: ids.caregiverId, body: 'Hello Alex', readAt: null });

    const unread = await request(app).get('/api/communication/unread').set(auth(ids.caregiverToken));
    expect(unread.body).toMatchObject({ total: 1, byUser: { [ids.elderId]: 1 } });

    const list = await request(app).get(`/api/communication/messages/${ids.elderId}`).set(auth(ids.caregiverToken));
    expect(list.body.messages).toHaveLength(1);
    expect(list.body.messages[0].deliveredAt).not.toBeNull();

    const read = await request(app).post(`/api/communication/messages/${ids.elderId}/read`).set(auth(ids.caregiverToken)).send();
    expect(read.body.updated).toBe(1);
    expect((await request(app).get('/api/communication/unread').set(auth(ids.caregiverToken))).body.total).toBe(0);

    const contacts = await request(app).get('/api/communication/contacts').set(auth(ids.caregiverToken));
    expect(contacts.body.contacts[0].lastMessage).toMatchObject({ body: 'Hello Alex', fromMe: false });
  });

  it('refuses messages and history between people without an ACCEPTED link (403), and after revoking', async () => {
    const { app } = buildTestApp();
    const ids = await setup(app);
    const blocked = await request(app).post('/api/communication/messages').set(auth(ids.strangerToken)).send({ recipientId: ids.elderId, body: 'hi' });
    expect(blocked.status).toBe(403);
    expect((await request(app).get(`/api/communication/messages/${ids.elderId}`).set(auth(ids.strangerToken))).status).toBe(403);
    expect((await request(app).post('/api/communication/messages').set(auth(ids.elderToken)).send({ recipientId: ids.elderId, body: 'me' })).status).toBe(403);

    await request(app).delete(`/api/family/links/${ids.linkId}`).set(auth(ids.elderToken)).send();
    const afterRevoke = await request(app).post('/api/communication/messages').set(auth(ids.caregiverToken)).send({ recipientId: ids.elderId, body: 'still there?' });
    expect(afterRevoke.status).toBe(403);
  });

  it('validates input strictly', async () => {
    const { app } = buildTestApp();
    const ids = await setup(app);
    expect((await request(app).post('/api/communication/messages').set(auth(ids.elderToken)).send({ recipientId: ids.caregiverId, body: '   ' })).status).toBe(400);
    expect((await request(app).post('/api/communication/messages').set(auth(ids.elderToken)).send({ recipientId: ids.caregiverId, body: 'x'.repeat(1001) })).status).toBe(400);
    expect((await request(app).post('/api/communication/messages').set(auth(ids.elderToken)).send({ recipientId: ids.caregiverId, body: 'x', record: true })).status).toBe(400);
    expect((await request(app).get('/api/communication/messages/not-a-uuid').set(auth(ids.elderToken))).status).toBe(400);
    expect((await request(app).get('/api/communication/contacts')).status).toBe(401);
  });

  it('returns an empty call history and the configured ICE servers', async () => {
    const { app } = buildTestApp({ iceConfig: { stunUrls: 'stun:stun.example.org:3478', turnUrls: '', turnUsername: '', turnCredential: '', turnSecret: '' } });
    const ids = await setup(app);
    expect((await request(app).get('/api/communication/calls').set(auth(ids.elderToken))).body.calls).toEqual([]);
    const ice = await request(app).get('/api/communication/ice-servers').set(auth(ids.elderToken));
    expect(ice.body.iceServers).toEqual([{ urls: ['stun:stun.example.org:3478'] }]);
    expect(ice.body.iceTransportPolicy).toBe('all');
  });

  it('tells the apps to use only the TURN relay when WEBRTC_FORCE_RELAY is on', async () => {
    const { app } = buildTestApp({
      iceConfig: { stunUrls: '', turnUrls: 'turn:turn.example.org:3478', turnUsername: '', turnCredential: '', turnSecret: 's', forceRelay: true },
    });
    const ids = await setup(app);
    const ice = await request(app).get('/api/communication/ice-servers').set(auth(ids.elderToken));
    expect(ice.body.iceTransportPolicy).toBe('relay');
    expect(ice.body.iceServers[0]).toMatchObject({ urls: ['turn:turn.example.org:3478'] });
  });
});

describe('iceServersFor', () => {
  it('generates short-lived coturn credentials from a shared secret', () => {
    const servers = iceServersFor('user-1', { stunUrls: '', turnUrls: 'turn:turn.example.org:3478', turnUsername: '', turnCredential: '', turnSecret: 'secret' }, 1_000_000, 60);
    expect(servers).toEqual([{ urls: ['turn:turn.example.org:3478'], username: '1060:user-1', credential: expect.any(String) }]);
  });
  it('never forces relay without a TURN server (the call could not connect)', () => {
    expect(iceTransportPolicy({ stunUrls: 'stun:s', turnUrls: '', turnUsername: '', turnCredential: '', turnSecret: '', forceRelay: true })).toBe('all');
  });
  it('uses static TURN credentials only when both are set', () => {
    expect(iceServersFor('u', { stunUrls: '', turnUrls: 'turn:t', turnUsername: 'a', turnCredential: '', turnSecret: '' })).toEqual([]);
    expect(iceServersFor('u', { stunUrls: '', turnUrls: 'turn:t', turnUsername: 'a', turnCredential: 'b', turnSecret: '' })).toEqual([{ urls: ['turn:t'], username: 'a', credential: 'b' }]);
  });
});
