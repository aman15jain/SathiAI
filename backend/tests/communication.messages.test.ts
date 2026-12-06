import request from 'supertest';
import type { Express } from 'express';
import { describe, expect, it } from 'vitest';
import { buildTestApp } from './helpers/buildTestApp';
import { AttachmentSigner, detectContentType, parseRange, validateUpload } from '../src/modules/communication/communication.attachments';

const elder = { email: 'elder@example.com', password: 'correct-horse-1', role: 'ELDER', fullName: 'Grandma Rose' };
const caregiver = { email: 'caregiver@example.com', password: 'correct-horse-2', role: 'CAREGIVER', fullName: 'Alex' };
const stranger = { email: 'stranger@example.com', password: 'correct-horse-3', role: 'CAREGIVER', fullName: 'Sam' };
const elder2 = { email: 'elder2@example.com', password: 'correct-horse-4', role: 'ELDER', fullName: 'Grandpa Joe' };

const auth = (t: string) => ({ Authorization: `Bearer ${t}` });

async function link(app: Express, caregiverToken: string, elderEmail: string, elderToken: string): Promise<string> {
  const invite = await request(app).post('/api/family/links').set(auth(caregiverToken)).send({ email: elderEmail });
  await request(app).patch(`/api/family/links/${invite.body.link.id}/accept`).set(auth(elderToken)).send();
  return invite.body.link.id as string;
}

async function setup(app: Express) {
  const e = await request(app).post('/api/auth/register').send(elder);
  const c = await request(app).post('/api/auth/register').send(caregiver);
  const s = await request(app).post('/api/auth/register').send(stranger);
  const linkId = await link(app, c.body.accessToken, elder.email, e.body.accessToken);
  return {
    linkId,
    elderId: e.body.user.id as string,
    caregiverId: c.body.user.id as string,
    strangerId: s.body.user.id as string,
    et: e.body.accessToken as string,
    ct: c.body.accessToken as string,
    st: s.body.accessToken as string,
  };
}

// Smallest real signatures for each accepted type.
const PNG = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(56, 7)]);
const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(60, 1)]);
const PDF = Buffer.concat([Buffer.from('%PDF-1.7\n'), Buffer.alloc(40, 32)]);
const M4A = Buffer.concat([Buffer.from([0, 0, 0, 0x18]), Buffer.from('ftypM4A '), Buffer.alloc(40, 0)]);
const MP4 = Buffer.concat([Buffer.from([0, 0, 0, 0x18]), Buffer.from('ftypisom'), Buffer.alloc(40, 0)]);
const WEBM = Buffer.concat([Buffer.from([0x1a, 0x45, 0xdf, 0xa3]), Buffer.alloc(40, 0)]);

function upload(app: Express, token: string, query: Record<string, string | number>, data: Buffer) {
  return request(app)
    .post('/api/communication/messages/attachment')
    .query(query)
    .set(auth(token))
    .set('Content-Type', 'application/octet-stream')
    .send(data);
}

describe('attachment validation (unit)', () => {
  it('detects types from the bytes, not the name, and per message kind', () => {
    expect(detectContentType('IMAGE', PNG, 'photo.exe')).toBe('image/png');
    expect(detectContentType('VOICE', M4A, 'x')).toBe('audio/mp4');
    expect(detectContentType('VOICE', MP4, 'x')).toBe('audio/mp4');
    expect(detectContentType('VIDEO', MP4, 'x')).toBe('video/mp4');
    expect(detectContentType('VOICE', WEBM, 'x')).toBe('audio/webm');
    expect(detectContentType('VIDEO', WEBM, 'x')).toBe('video/webm');
    expect(detectContentType('FILE', Buffer.from('MZ\x90\x00 executable'), 'report.pdf')).toBeNull();
    expect(detectContentType('FILE', Buffer.from('plain notes'), 'notes.txt')).toBe('text/plain; charset=utf-8');
    expect(detectContentType('FILE', Buffer.from([0x50, 0x4b, 0x03, 0x04, 1, 2]), 'archive.zip')).toBeNull();
    expect(detectContentType('FILE', Buffer.from([0x50, 0x4b, 0x03, 0x04, 1, 2]), 'list.docx')).toContain('wordprocessingml');
  });

  it('refuses the wrong kind, oversize files and over-long voice notes, and cleans file names', () => {
    expect(() => validateUpload('IMAGE', PDF, 'a.pdf', undefined)).toThrow(/can't be sent/);
    expect(() => validateUpload('VOICE', Buffer.concat([M4A, Buffer.alloc(5 * 1024 * 1024)]), 'v.m4a', 1000)).toThrow(/too large/);
    expect(() => validateUpload('VOICE', M4A, 'v.m4a', 6 * 60 * 1000)).toThrow(/5 minutes/);
    expect(validateUpload('FILE', PDF, '../../etc/"re<port>".pdf', undefined).fileName).toBe('report.pdf');
    expect(validateUpload('IMAGE', JPEG, undefined, undefined).fileName).toBe('image.jpg');
  });

  it('signs URLs for one viewer and one attachment until they expire', () => {
    let now = Date.UTC(2026, 11, 6, 10, 15);
    const signer = new AttachmentSigner('secret', () => now);
    const { url, expiresAt } = signer.sign('att-1', 'user-1');
    const q = new URL(url, 'http://x').searchParams;
    const exp = Number(q.get('exp'));
    expect(expiresAt).toBe('2026-12-06T17:00:00.000Z'); // rounded up to the hour, so the URL is reusable
    expect(signer.sign('att-1', 'user-1').url).toBe(url);
    expect(signer.verify('att-1', 'user-1', exp, q.get('sig')!)).toBe(true);
    expect(signer.verify('att-1', 'user-2', exp, q.get('sig')!)).toBe(false);
    expect(signer.verify('att-2', 'user-1', exp, q.get('sig')!)).toBe(false);
    expect(signer.verify('att-1', 'user-1', exp + 3600, q.get('sig')!)).toBe(false);
    expect(new AttachmentSigner('other', () => now).verify('att-1', 'user-1', exp, q.get('sig')!)).toBe(false);
    now = exp * 1000 + 1;
    expect(signer.verify('att-1', 'user-1', exp, q.get('sig')!)).toBe(false);
  });

  it('parses byte ranges', () => {
    expect(parseRange(undefined, 10)).toBeNull();
    expect(parseRange('bytes=0-3', 10)).toEqual({ start: 0, end: 3 });
    expect(parseRange('bytes=5-', 10)).toEqual({ start: 5, end: 9 });
    expect(parseRange('bytes=-4', 10)).toEqual({ start: 6, end: 9 });
    expect(parseRange('bytes=0-100', 10)).toEqual({ start: 0, end: 9 });
    expect(parseRange('bytes=10-', 10)).toBe('invalid');
    expect(parseRange('bytes=0-1,4-5', 10)).toBe('invalid');
  });
});

describe('message attachments', () => {
  it('sends a photo; both sides download it through their own signed URL', async () => {
    const { app } = buildTestApp();
    const ids = await setup(app);
    const sent = await upload(app, ids.et, { recipientId: ids.caregiverId, kind: 'IMAGE', fileName: 'garden.png', caption: ' Look! ' }, PNG);
    expect(sent.status).toBe(201);
    expect(sent.body.message).toMatchObject({ kind: 'IMAGE', body: 'Look!', attachment: { mimeType: 'image/png', fileName: 'garden.png', sizeBytes: PNG.length } });
    expect(sent.body.message.attachment.url).toMatch(/^\/api\/communication\/attachments\/[0-9a-f-]+\/content\?u=/);

    const own = await request(app).get(sent.body.message.attachment.url);
    expect(own.status).toBe(200);
    expect(own.headers['content-type']).toBe('image/png');
    expect(own.headers['x-content-type-options']).toBe('nosniff');
    expect(own.headers['cross-origin-resource-policy']).toBe('cross-origin');
    expect(Buffer.compare(own.body as Buffer, PNG)).toBe(0);

    const list = await request(app).get(`/api/communication/messages/${ids.elderId}`).set(auth(ids.ct));
    const theirs = list.body.messages[0].attachment;
    expect(theirs.url).not.toBe(sent.body.message.attachment.url); // signed for the caregiver
    expect((await request(app).get(theirs.url)).status).toBe(200);

    const contacts = await request(app).get('/api/communication/contacts').set(auth(ids.ct));
    expect(contacts.body.contacts[0].lastMessage).toMatchObject({ kind: 'IMAGE', body: 'Look!' });
  });

  it('serves byte ranges for audio and video seeking', async () => {
    const { app } = buildTestApp();
    const ids = await setup(app);
    const sent = await upload(app, ids.ct, { recipientId: ids.elderId, kind: 'VOICE', durationMs: 4200 }, M4A);
    expect(sent.body.message).toMatchObject({ kind: 'VOICE', attachment: { mimeType: 'audio/mp4', durationMs: 4200, fileName: 'voice.m4a' } });
    const url = sent.body.message.attachment.url as string;
    const part = await request(app).get(url).set('Range', 'bytes=4-11').buffer(true).parse((res, cb) => {
      const chunks: Buffer[] = [];
      res.on('data', (c: Buffer) => chunks.push(c));
      res.on('end', () => cb(null, Buffer.concat(chunks)));
    });
    expect(part.status).toBe(206);
    expect(part.headers['content-range']).toBe(`bytes 4-11/${M4A.length}`);
    expect((part.body as Buffer).toString('latin1')).toBe('ftypM4A ');
    expect((await request(app).get(url).set('Range', `bytes=${M4A.length}-`)).status).toBe(416);
  });

  it('rejects unsupported, empty and mislabelled files with friendly errors', async () => {
    const { app } = buildTestApp();
    const ids = await setup(app);
    const exe = await upload(app, ids.et, { recipientId: ids.caregiverId, kind: 'FILE', fileName: 'invoice.pdf' }, Buffer.from('MZ\x90\x00not really a pdf'));
    expect(exe.status).toBe(415);
    expect(exe.body.error?.message ?? exe.body.message).toMatch(/can't be sent/);
    expect((await upload(app, ids.et, { recipientId: ids.caregiverId, kind: 'IMAGE' }, PDF)).status).toBe(415);
    expect((await upload(app, ids.et, { recipientId: ids.caregiverId, kind: 'IMAGE' }, Buffer.alloc(0))).status).toBe(400);
    expect((await upload(app, ids.et, { recipientId: ids.caregiverId, kind: 'SCRIPT' }, PNG)).status).toBe(400);
    expect((await upload(app, ids.et, { recipientId: ids.caregiverId, kind: 'IMAGE', extra: 'x' }, PNG)).status).toBe(400);
  });

  it('only linked family can send or download, and revoking the link stops downloads', async () => {
    const { app } = buildTestApp();
    const ids = await setup(app);
    expect((await upload(app, ids.st, { recipientId: ids.elderId, kind: 'IMAGE' }, PNG)).status).toBe(403);
    expect((await upload(app, '', { recipientId: ids.elderId, kind: 'IMAGE' }, PNG)).status).toBe(401);

    const sent = await upload(app, ids.et, { recipientId: ids.caregiverId, kind: 'FILE', fileName: 'report.pdf' }, PDF);
    const url = sent.body.message.attachment.url as string;
    const ok = await request(app).get(url);
    expect(ok.status).toBe(200);
    expect(ok.headers['content-disposition']).toContain('inline; filename="report.pdf"');

    // A tampered or re-targeted URL is refused.
    expect((await request(app).get(url.replace(/sig=[^&]+/, 'sig=AAAA'))).status).toBe(403);
    expect((await request(app).get(url.replace(/u=[^&]+/, `u=${ids.strangerId}`))).status).toBe(403);
    expect((await request(app).get(url.replace(/sig=[^&]+/, ''))).status).toBe(400);

    await request(app).delete(`/api/family/links/${ids.linkId}`).set(auth(ids.et));
    expect((await request(app).get(url)).status).toBe(404);
  });
});

describe('contact photos', () => {
  it('shows a linked family member their photo, and nobody else', async () => {
    const { app } = buildTestApp();
    const ids = await setup(app);
    const put = await request(app).put('/api/users/me/photo').set(auth(ids.et)).set('Content-Type', 'image/png').send(PNG);
    expect(put.status).toBe(200);
    const contacts = await request(app).get('/api/communication/contacts').set(auth(ids.ct));
    expect(contacts.body.contacts[0].photoUpdatedAt).toEqual(expect.any(String));
    const photo = await request(app).get(`/api/communication/contacts/${ids.elderId}/photo`).set(auth(ids.ct));
    expect(photo.status).toBe(200);
    expect(photo.headers['content-type']).toBe('image/png');
    expect((await request(app).get(`/api/communication/contacts/${ids.elderId}/photo`).set(auth(ids.st))).status).toBe(403);
    expect((await request(app).get(`/api/communication/contacts/${ids.caregiverId}/photo`).set(auth(ids.et))).status).toBe(404);
  });
});

describe('message search, typing and notifications', () => {
  it('searches contacts by name and messages by text or file name, only within linked family', async () => {
    const { app, communication } = buildTestApp();
    const ids = await setup(app);
    await request(app).post('/api/communication/messages').set(auth(ids.et)).send({ recipientId: ids.caregiverId, body: 'Doctor visit on Friday' });
    await upload(app, ids.ct, { recipientId: ids.elderId, kind: 'FILE', fileName: 'Doctor letter.pdf' }, PDF);
    // A message with someone who is not a linked contact never shows up.
    await communication.createMessage({ senderId: ids.strangerId, recipientId: ids.elderId, body: 'doctor spam' });

    const r = await request(app).get('/api/communication/search').query({ q: 'doctor' }).set(auth(ids.et));
    expect(r.status).toBe(200);
    expect(r.body.messages).toHaveLength(2);
    expect(r.body.messages.every((m: { peerId: string; peerName: string }) => m.peerId === ids.caregiverId && m.peerName === 'Alex')).toBe(true);
    expect(r.body.contacts).toEqual([]);

    const byName = await request(app).get('/api/communication/search').query({ q: 'ale' }).set(auth(ids.et));
    expect(byName.body.contacts.map((c: { userId: string }) => c.userId)).toEqual([ids.caregiverId]);
    expect((await request(app).get('/api/communication/search').query({ q: 'd' }).set(auth(ids.et))).body).toMatchObject({ contacts: [], messages: [] });
    expect((await request(app).get('/api/communication/search').query({ q: 'doctor' }).set(auth(ids.st))).body.messages).toEqual([]);
  });

  it('typing indicators need an accepted link', async () => {
    const t = buildTestApp();
    const ids = await setup(t.app);
    const events: [string, string, unknown][] = [];
    t.communicationService.attachEvents({ emitToUser: (u, e, p) => (events.push([u, e, p]), true), isOnline: () => true });
    await t.communicationService.typing(ids.elderId, ids.caregiverId, true);
    expect(events).toContainEqual([ids.caregiverId, 'typing', { userId: ids.elderId, typing: true }]);
    await expect(t.communicationService.typing(ids.strangerId, ids.elderId, true)).rejects.toMatchObject({ statusCode: 403 });
  });

  it('notifies an offline recipient once per sender, and clears it when the chat is read', async () => {
    const { app, notifications } = buildTestApp();
    const ids = await setup(app);
    for (const body of ['Hello', 'Are you there?']) {
      await request(app).post('/api/communication/messages').set(auth(ids.et)).send({ recipientId: ids.caregiverId, body });
    }
    await upload(app, ids.et, { recipientId: ids.caregiverId, kind: 'IMAGE' }, PNG);
    const mine = (await notifications.listForUser(ids.caregiverId, true)).filter((n) => n.type === 'NEW_MESSAGE');
    expect(mine).toHaveLength(1);
    expect(mine[0]).toMatchObject({ title: 'New message from Grandma Rose', body: 'Hello', data: { senderId: ids.elderId } });

    await request(app).post(`/api/communication/messages/${ids.elderId}/read`).set(auth(ids.ct)).send();
    expect((await notifications.listForUser(ids.caregiverId, true)).filter((n) => n.type === 'NEW_MESSAGE')).toHaveLength(0);

    await upload(app, ids.et, { recipientId: ids.caregiverId, kind: 'IMAGE' }, PNG);
    const next = (await notifications.listForUser(ids.caregiverId, true)).filter((n) => n.type === 'NEW_MESSAGE');
    expect(next[0]?.body).toBe('Photo');
  });

  it('pages back through history with before=', async () => {
    const { app, communication } = buildTestApp();
    const ids = await setup(app);
    let t = Date.UTC(2026, 11, 1, 9);
    communication.clock = () => new Date((t += 60_000));
    for (let i = 1; i <= 5; i++) await request(app).post('/api/communication/messages').set(auth(ids.et)).send({ recipientId: ids.caregiverId, body: `m${i}` });
    const latest = await request(app).get(`/api/communication/messages/${ids.elderId}`).query({ limit: 2 }).set(auth(ids.ct));
    expect(latest.body.messages.map((m: { body: string }) => m.body)).toEqual(['m4', 'm5']);
    const older = await request(app).get(`/api/communication/messages/${ids.elderId}`).query({ limit: 2, before: latest.body.messages[0].createdAt }).set(auth(ids.ct));
    expect(older.body.messages.map((m: { body: string }) => m.body)).toEqual(['m2', 'm3']);
  });
});

describe('smart cards', () => {
  async function seed(t: ReturnType<typeof buildTestApp>, elderId: string) {
    const med = await t.medicines.createMedicine({ elderId, name: 'Metformin', dosage: '500 mg' });
    await t.doses.createManySkipDuplicates([{ scheduleId: 'sched-1', medicineId: med.id, elderId, scheduledFor: new Date(Date.now() + 60 * 60 * 1000) }]);
    const [dose] = await t.doses.listForElderInRange(elderId, new Date(Date.now() - 864e5), new Date(Date.now() + 864e5));
    const concern = await t.medicationSafety.createConcern({
      elderId,
      medicineId: med.id,
      type: 'DUPLICATE_INGREDIENT',
      severity: 'WARNING',
      origin: 'CONFIGURATION',
      fingerprint: 'fp-1',
      title: 'Two medicines contain metformin',
      detail: 'Please check with the doctor.',
      evidence: {},
      detectedAt: new Date(),
    });
    return { dose: dose!, concern };
  }

  it('offers and shares cards from real records, read live for both participants', async () => {
    const t = buildTestApp();
    const ids = await setup(t.app);
    const { dose, concern } = await seed(t, ids.elderId);

    const options = await request(t.app).get(`/api/communication/cards/options/${ids.elderId}`).set(auth(ids.ct));
    expect(options.status).toBe(200);
    expect(options.body).toMatchObject({ elderId: ids.elderId, health: { available: false, reason: 'NOT_SHARED' } });
    expect(options.body.doses).toEqual([expect.objectContaining({ id: dose.id, medicineName: 'Metformin', dosage: '500 mg', status: 'SCHEDULED' })]);
    expect(options.body.concerns).toEqual([expect.objectContaining({ id: concern.id, title: 'Two medicines contain metformin' })]);

    const sent = await request(t.app).post('/api/communication/messages/card').set(auth(ids.ct)).send({ recipientId: ids.elderId, type: 'MEDICATION_REMINDER', refId: dose.id });
    expect(sent.status).toBe(201);
    expect(sent.body.message).toMatchObject({ kind: 'CARD', card: { type: 'MEDICATION_REMINDER', refId: dose.id }, body: 'Medication reminder: Metformin' });

    // The card shows the dose as it is now, not as it was when sent.
    await t.doses.updateStatus(dose.id, { status: 'TAKEN', takenAt: new Date() } as never);
    const card = await request(t.app).get(`/api/communication/messages/${sent.body.message.id}/card`).set(auth(ids.et));
    expect(card.body.card).toMatchObject({ type: 'MEDICATION_REMINDER', available: true, dose: { status: 'TAKEN' } });
    expect((await request(t.app).get(`/api/communication/messages/${sent.body.message.id}/card`).set(auth(ids.st))).status).toBe(404);

    const alert = await request(t.app).post('/api/communication/messages/card').set(auth(ids.et)).send({ recipientId: ids.caregiverId, type: 'SAFETY_ALERT', refId: concern.id });
    expect(alert.status).toBe(201);
    const alertCard = await request(t.app).get(`/api/communication/messages/${alert.body.message.id}/card`).set(auth(ids.ct));
    expect(alertCard.body.card).toMatchObject({ available: true, concern: { severity: 'WARNING', status: 'OPEN' } });
  });

  it("refuses references that belong to another elder, and health cards without the elder's consent", async () => {
    const t = buildTestApp();
    const ids = await setup(t.app);
    const e2 = await request(t.app).post('/api/auth/register').send(elder2);
    const elder2Id = e2.body.user.id as string;
    // The caregiver looks after two elders: a dose of one can't be shared into the other's chat.
    await link(t.app, ids.ct, elder2.email, e2.body.accessToken);
    const other = await seed(t, elder2Id);

    const wrong = await request(t.app).post('/api/communication/messages/card').set(auth(ids.ct)).send({ recipientId: ids.elderId, type: 'MEDICATION_REMINDER', refId: other.dose.id });
    expect(wrong.status).toBe(404);
    const wrongAlert = await request(t.app).post('/api/communication/messages/card').set(auth(ids.ct)).send({ recipientId: ids.elderId, type: 'SAFETY_ALERT', refId: other.concern.id });
    expect(wrongAlert.status).toBe(404);
    expect((await request(t.app).post('/api/communication/messages/card').set(auth(ids.st)).send({ recipientId: ids.elderId, type: 'HEALTH_UPDATE' })).status).toBe(403);

    const health = await request(t.app).post('/api/communication/messages/card').set(auth(ids.et)).send({ recipientId: ids.caregiverId, type: 'HEALTH_UPDATE' });
    expect(health.status).toBe(403);

    await request(t.app).put('/api/wearables/sharing').set(auth(ids.et)).send({ shareWithCaregivers: true });
    const noData = await request(t.app).post('/api/communication/messages/card').set(auth(ids.et)).send({ recipientId: ids.caregiverId, type: 'HEALTH_UPDATE' });
    expect(noData.status).toBe(404);

    const now = new Date();
    await t.wearables.saveRecords([
      { elderId: ids.elderId, origin: 'REAL', platform: 'HEALTH_CONNECT', metricType: 'STEPS', value: 3200, unit: 'count', startTime: new Date(now.getTime() - 30 * 60_000), endTime: new Date(now.getTime() - 60_000), sourceName: 'Health Connect', sourceDevice: null, externalId: 's1', dedupeKey: 's1', metadata: null, syncedAt: now, replaceExisting: false },
    ] as never);
    const sent = await request(t.app).post('/api/communication/messages/card').set(auth(ids.et)).send({ recipientId: ids.caregiverId, type: 'HEALTH_UPDATE' });
    expect(sent.status).toBe(201);
    const seen = await request(t.app).get(`/api/communication/messages/${sent.body.message.id}/card`).set(auth(ids.ct));
    expect(seen.body.card).toMatchObject({ type: 'HEALTH_UPDATE', available: true, health: { steps: 3200, demoLabel: null } });

    // Turning sharing off hides it from the caregiver again; the elder still sees their own data.
    await request(t.app).put('/api/wearables/sharing').set(auth(ids.et)).send({ shareWithCaregivers: false });
    expect((await request(t.app).get(`/api/communication/messages/${sent.body.message.id}/card`).set(auth(ids.ct))).body.card).toEqual({ type: 'HEALTH_UPDATE', available: false, reason: 'NOT_SHARED' });
    expect((await request(t.app).get(`/api/communication/messages/${sent.body.message.id}/card`).set(auth(ids.et))).body.card.available).toBe(true);
  });
});
