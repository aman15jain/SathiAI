import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { buildTestApp } from './helpers/buildTestApp';

const elder = { email: 'elder@example.com', password: 'correct-horse-1', role: 'ELDER', fullName: 'Grandma Rose' };
const caregiver = { email: 'caregiver@example.com', password: 'correct-horse-2', role: 'CAREGIVER', fullName: 'Alex' };

describe('GET /api/users/me', () => {
  it('includes notifyOnMissedDose (default true) for a caregiver, and omits it for an elder', async () => {
    const { app } = buildTestApp();
    const elderRes = await request(app).post('/api/auth/register').send(elder);
    const caregiverRes = await request(app).post('/api/auth/register').send(caregiver);

    const elderMe = await request(app).get('/api/users/me').set('Authorization', `Bearer ${elderRes.body.accessToken}`);
    expect(elderMe.body.notifyOnMissedDose).toBeUndefined();

    const caregiverMe = await request(app).get('/api/users/me').set('Authorization', `Bearer ${caregiverRes.body.accessToken}`);
    expect(caregiverMe.body.notifyOnMissedDose).toBe(true);
  });
});

describe('PATCH /api/users/me/notification-preferences', () => {
  it('lets a caregiver mute missed-dose alerts, reflected back on GET /api/users/me', async () => {
    const { app } = buildTestApp();
    const caregiverRes = await request(app).post('/api/auth/register').send(caregiver);
    const token = caregiverRes.body.accessToken as string;

    const patch = await request(app)
      .patch('/api/users/me/notification-preferences')
      .set('Authorization', `Bearer ${token}`)
      .send({ notifyOnMissedDose: false });
    expect(patch.status).toBe(200);
    expect(patch.body.notifyOnMissedDose).toBe(false);

    const me = await request(app).get('/api/users/me').set('Authorization', `Bearer ${token}`);
    expect(me.body.notifyOnMissedDose).toBe(false);
  });

  it('blocks an elder from setting notification preferences', async () => {
    const { app } = buildTestApp();
    const elderRes = await request(app).post('/api/auth/register').send(elder);

    const res = await request(app)
      .patch('/api/users/me/notification-preferences')
      .set('Authorization', `Bearer ${elderRes.body.accessToken}`)
      .send({ notifyOnMissedDose: false });
    expect(res.status).toBe(403);
  });

  it('rejects a non-boolean value', async () => {
    const { app } = buildTestApp();
    const caregiverRes = await request(app).post('/api/auth/register').send(caregiver);

    const res = await request(app)
      .patch('/api/users/me/notification-preferences')
      .set('Authorization', `Bearer ${caregiverRes.body.accessToken}`)
      .send({ notifyOnMissedDose: 'nope' });
    expect(res.status).toBe(400);
  });
});

describe('PATCH /api/users/me (Edit Profile)', () => {
  it('updates name, phone and language for an elder, reflected on GET /api/users/me', async () => {
    const { app, audit } = buildTestApp();
    const elderRes = await request(app).post('/api/auth/register').send(elder);
    const token = elderRes.body.accessToken as string;

    const patch = await request(app)
      .patch('/api/users/me')
      .set('Authorization', `Bearer ${token}`)
      .send({ fullName: '  Rose Sharma ', phone: '+91 98765 43210', preferredLanguage: 'hi' });
    expect(patch.status).toBe(200);
    expect(patch.body).toMatchObject({ fullName: 'Rose Sharma', phone: '+91 98765 43210', preferredLanguage: 'hi' });

    const me = await request(app).get('/api/users/me').set('Authorization', `Bearer ${token}`);
    expect(me.body).toMatchObject({ fullName: 'Rose Sharma', phone: '+91 98765 43210', preferredLanguage: 'hi' });

    const entry = audit.entries.find((e) => e.action === 'PROFILE_UPDATED');
    expect(entry?.metadata).toEqual({ fields: ['fullName', 'phone', 'preferredLanguage'] });
    // Never the values themselves.
    expect(JSON.stringify(entry)).not.toContain('98765');
  });

  it('works for a caregiver and clears the phone with an empty string', async () => {
    const { app } = buildTestApp();
    const caregiverRes = await request(app).post('/api/auth/register').send(caregiver);
    const token = caregiverRes.body.accessToken as string;

    await request(app).patch('/api/users/me').set('Authorization', `Bearer ${token}`).send({ phone: '011-2345 6789' });
    const cleared = await request(app).patch('/api/users/me').set('Authorization', `Bearer ${token}`).send({ phone: '' });
    expect(cleared.status).toBe(200);
    expect(cleared.body.phone).toBeNull();
    expect(cleared.body.fullName).toBe('Alex');
  });

  it('rejects unsupported languages, blank names, bad phones, unknown fields and empty bodies', async () => {
    const { app } = buildTestApp();
    const elderRes = await request(app).post('/api/auth/register').send(elder);
    const send = (body: object) => request(app).patch('/api/users/me').set('Authorization', `Bearer ${elderRes.body.accessToken}`).send(body);

    expect((await send({ preferredLanguage: 'fr' })).status).toBe(400);
    expect((await send({ fullName: '   ' })).status).toBe(400);
    expect((await send({ phone: 'not a phone' })).status).toBe(400);
    expect((await send({ role: 'CAREGIVER' })).status).toBe(400);
    expect((await send({ email: 'x@example.com' })).status).toBe(400);
    expect((await send({})).status).toBe(400);
  });

  it('requires authentication', async () => {
    const { app } = buildTestApp();
    expect((await request(app).patch('/api/users/me').send({ fullName: 'X' })).status).toBe(401);
  });
});

const PNG = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(64, 7)]);
const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(64, 3)]);

describe('profile photo (/api/users/me/photo)', () => {
  it('reports memberSince and no photo on a fresh account', async () => {
    const { app } = buildTestApp();
    const reg = await request(app).post('/api/auth/register').send(elder);
    const me = await request(app).get('/api/users/me').set('Authorization', `Bearer ${reg.body.accessToken}`);
    expect(me.status).toBe(200);
    expect(Number.isNaN(Date.parse(me.body.memberSince))).toBe(false);
    expect(me.body.photoUpdatedAt).toBeNull();

    const photo = await request(app).get('/api/users/me/photo').set('Authorization', `Bearer ${reg.body.accessToken}`);
    expect(photo.status).toBe(404);
  });

  it('uploads, serves, replaces and removes the signed-in user’s own photo (both roles)', async () => {
    const { app, audit } = buildTestApp();
    for (const account of [elder, caregiver]) {
      const reg = await request(app).post('/api/auth/register').send(account);
      const auth = `Bearer ${reg.body.accessToken}`;

      const up = await request(app).put('/api/users/me/photo').set('Authorization', auth).set('Content-Type', 'image/png').send(PNG);
      expect(up.status).toBe(200);
      expect(up.body.photoUpdatedAt).toEqual(expect.any(String));
      expect(up.body.email).toBe(account.email);

      const got = await request(app).get('/api/users/me/photo').set('Authorization', auth).buffer(true).parse((res, cb) => {
        const chunks: Buffer[] = [];
        res.on('data', (c: Buffer) => chunks.push(c));
        res.on('end', () => cb(null, Buffer.concat(chunks)));
      });
      expect(got.status).toBe(200);
      expect(got.headers['content-type']).toBe('image/png');
      expect(got.headers['cache-control']).toBe('private, no-store');
      expect(Buffer.compare(got.body as Buffer, PNG)).toBe(0);

      // Replacing it stores what the bytes are, not what the header claimed.
      const replace = await request(app).put('/api/users/me/photo').set('Authorization', auth).set('Content-Type', 'image/png').send(JPEG);
      expect(replace.status).toBe(200);
      const after = await request(app).get('/api/users/me/photo').set('Authorization', auth);
      expect(after.headers['content-type']).toBe('image/jpeg');

      const del = await request(app).delete('/api/users/me/photo').set('Authorization', auth);
      expect(del.status).toBe(200);
      expect(del.body.photoUpdatedAt).toBeNull();
      expect((await request(app).get('/api/users/me/photo').set('Authorization', auth)).status).toBe(404);
    }
    const photoAudits = audit.entries.filter((e) => e.action === 'PROFILE_UPDATED');
    expect(photoAudits.length).toBe(6);
    // The audit trail never carries the image.
    expect(JSON.stringify(photoAudits)).not.toContain(PNG.toString('base64'));
  });

  it('rejects bytes that are not an image, a non-image content type, and an oversized upload', async () => {
    const { app } = buildTestApp();
    const reg = await request(app).post('/api/auth/register').send(elder);
    const auth = `Bearer ${reg.body.accessToken}`;

    const fake = await request(app).put('/api/users/me/photo').set('Authorization', auth).set('Content-Type', 'image/jpeg').send(Buffer.from('<script>alert(1)</script>'));
    expect(fake.status).toBe(415);

    const json = await request(app).put('/api/users/me/photo').set('Authorization', auth).send({ photo: 'abc' });
    expect(json.status).toBe(415);

    const big = Buffer.concat([JPEG, Buffer.alloc(2 * 1024 * 1024 + 1)]);
    const tooBig = await request(app).put('/api/users/me/photo').set('Authorization', auth).set('Content-Type', 'image/jpeg').send(big);
    expect(tooBig.status).toBe(413);
    expect(tooBig.body.error.code).toBe('PAYLOAD_TOO_LARGE');

    const empty = await request(app).put('/api/users/me/photo').set('Authorization', auth).set('Content-Type', 'image/jpeg').send(Buffer.alloc(0));
    expect([400, 415]).toContain(empty.status);
  });

  it('requires authentication', async () => {
    const { app } = buildTestApp();
    expect((await request(app).get('/api/users/me/photo')).status).toBe(401);
    expect((await request(app).put('/api/users/me/photo').set('Content-Type', 'image/png').send(PNG)).status).toBe(401);
    expect((await request(app).delete('/api/users/me/photo')).status).toBe(401);
  });
});
