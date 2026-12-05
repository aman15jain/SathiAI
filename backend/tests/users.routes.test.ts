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
