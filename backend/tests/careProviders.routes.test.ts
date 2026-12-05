import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { MAX_CARE_PROVIDERS_PER_ELDER } from '../src/modules/careProviders/careProviders.service';
import { buildTestApp } from './helpers/buildTestApp';

const elder = { email: 'elder@example.com', password: 'correct-horse-1', role: 'ELDER', fullName: 'Grandma Rose' };
const caregiver = { email: 'caregiver@example.com', password: 'correct-horse-2', role: 'CAREGIVER', fullName: 'Alex' };
const stranger = { email: 'stranger@example.com', password: 'correct-horse-3', role: 'CAREGIVER', fullName: 'Sam' };

async function setup() {
  const ctx = buildTestApp();
  const { app } = ctx;
  const elderRes = await request(app).post('/api/auth/register').send(elder);
  const caregiverRes = await request(app).post('/api/auth/register').send(caregiver);
  const strangerRes = await request(app).post('/api/auth/register').send(stranger);
  const invite = await request(app).post('/api/family/links').set('Authorization', `Bearer ${caregiverRes.body.accessToken}`).send({ email: elder.email });
  await request(app).patch(`/api/family/links/${invite.body.link.id}/accept`).set('Authorization', `Bearer ${elderRes.body.accessToken}`).send();
  return {
    ...ctx,
    elderId: elderRes.body.user.id as string,
    elderToken: elderRes.body.accessToken as string,
    caregiverToken: caregiverRes.body.accessToken as string,
    strangerToken: strangerRes.body.accessToken as string,
  };
}

const nurse = { serviceType: 'NURSING', name: 'Sister Meera', phone: '+91 98765 43210', organization: 'City Home Nursing', visitSchedule: 'Mon, Wed, Fri at 10 am' };

describe('care providers (Find Care)', () => {
  it('lets a linked caregiver add a provider that both caregiver and elder can list', async () => {
    const { app, elderId, elderToken, caregiverToken, audit } = await setup();

    const created = await request(app).post('/api/care-providers').set('Authorization', `Bearer ${caregiverToken}`).send({ elderId, ...nurse });
    expect(created.status).toBe(201);
    expect(created.body.provider).toMatchObject({ ...nurse, elderId, addedByName: 'Alex', notes: null });
    expect(audit.entries.some((e) => e.action === 'CARE_PROVIDER_ADDED')).toBe(true);

    const asCaregiver = await request(app).get(`/api/care-providers?elderId=${elderId}`).set('Authorization', `Bearer ${caregiverToken}`);
    expect(asCaregiver.status).toBe(200);
    expect(asCaregiver.body.providers).toHaveLength(1);

    const asElder = await request(app).get('/api/care-providers').set('Authorization', `Bearer ${elderToken}`);
    expect(asElder.status).toBe(200);
    expect(asElder.body.providers[0].name).toBe('Sister Meera');
  });

  it('starts empty: nothing is listed that the family did not add', async () => {
    const { app, elderToken } = await setup();
    const res = await request(app).get('/api/care-providers').set('Authorization', `Bearer ${elderToken}`);
    expect(res.body.providers).toEqual([]);
  });

  it('keeps the elder read-only', async () => {
    const { app, elderId, elderToken, caregiverToken } = await setup();
    const created = await request(app).post('/api/care-providers').set('Authorization', `Bearer ${caregiverToken}`).send({ elderId, ...nurse });
    const id = created.body.provider.id as string;

    expect((await request(app).post('/api/care-providers').set('Authorization', `Bearer ${elderToken}`).send({ elderId, ...nurse })).status).toBe(403);
    expect((await request(app).patch(`/api/care-providers/${id}`).set('Authorization', `Bearer ${elderToken}`).send({ name: 'X' })).status).toBe(403);
    expect((await request(app).delete(`/api/care-providers/${id}`).set('Authorization', `Bearer ${elderToken}`)).status).toBe(403);
  });

  it('blocks a caregiver without an accepted link from seeing or changing anything', async () => {
    const { app, elderId, caregiverToken, strangerToken } = await setup();
    const created = await request(app).post('/api/care-providers').set('Authorization', `Bearer ${caregiverToken}`).send({ elderId, ...nurse });
    const id = created.body.provider.id as string;

    expect((await request(app).get(`/api/care-providers?elderId=${elderId}`).set('Authorization', `Bearer ${strangerToken}`)).status).toBe(403);
    expect((await request(app).post('/api/care-providers').set('Authorization', `Bearer ${strangerToken}`).send({ elderId, ...nurse })).status).toBe(403);
    // By id: reported as not found so ids can't be probed.
    expect((await request(app).patch(`/api/care-providers/${id}`).set('Authorization', `Bearer ${strangerToken}`).send({ name: 'X' })).status).toBe(404);
    expect((await request(app).delete(`/api/care-providers/${id}`).set('Authorization', `Bearer ${strangerToken}`)).status).toBe(404);
  });

  it('requires elderId for a caregiver list', async () => {
    const { app, caregiverToken } = await setup();
    expect((await request(app).get('/api/care-providers').set('Authorization', `Bearer ${caregiverToken}`)).status).toBe(400);
  });

  it('updates and clears optional fields, then deletes', async () => {
    const { app, elderId, caregiverToken, audit } = await setup();
    const created = await request(app).post('/api/care-providers').set('Authorization', `Bearer ${caregiverToken}`).send({ elderId, ...nurse });
    const id = created.body.provider.id as string;

    const updated = await request(app)
      .patch(`/api/care-providers/${id}`)
      .set('Authorization', `Bearer ${caregiverToken}`)
      .send({ serviceType: 'PHYSIOTHERAPY', organization: '', visitSchedule: null, notes: 'Knee exercises' });
    expect(updated.status).toBe(200);
    expect(updated.body.provider).toMatchObject({ serviceType: 'PHYSIOTHERAPY', name: 'Sister Meera', organization: null, visitSchedule: null, notes: 'Knee exercises' });
    expect(audit.entries.find((e) => e.action === 'CARE_PROVIDER_UPDATED')?.metadata).toMatchObject({ fields: ['serviceType', 'organization', 'visitSchedule', 'notes'] });

    expect((await request(app).delete(`/api/care-providers/${id}`).set('Authorization', `Bearer ${caregiverToken}`)).status).toBe(204);
    expect((await request(app).delete(`/api/care-providers/${id}`).set('Authorization', `Bearer ${caregiverToken}`)).status).toBe(404);
  });

  it('validates input', async () => {
    const { app, elderId, caregiverToken } = await setup();
    const post = (body: object) => request(app).post('/api/care-providers').set('Authorization', `Bearer ${caregiverToken}`).send(body);
    expect((await post({ elderId, ...nurse, serviceType: 'SURGEON' })).status).toBe(400);
    expect((await post({ elderId, ...nurse, phone: 'call me' })).status).toBe(400);
    expect((await post({ elderId, ...nurse, phone: '12' })).status).toBe(400);
    expect((await post({ elderId, ...nurse, name: '  ' })).status).toBe(400);
    expect((await post({ elderId, ...nurse, rating: 5 })).status).toBe(400);
    expect((await post({ ...nurse })).status).toBe(400);

    const created = await post({ elderId, ...nurse });
    const empty = await request(app).patch(`/api/care-providers/${created.body.provider.id}`).set('Authorization', `Bearer ${caregiverToken}`).send({});
    expect(empty.status).toBe(400);
  });

  it(`caps one elder's list at ${MAX_CARE_PROVIDERS_PER_ELDER}`, async () => {
    const { app, elderId, caregiverToken, careProviders } = await setup();
    for (let i = 0; i < MAX_CARE_PROVIDERS_PER_ELDER; i++) {
      await careProviders.create({ elderId, addedById: null as unknown as string, serviceType: 'OTHER', name: `P${i}`, phone: '1234567' });
    }
    const res = await request(app).post('/api/care-providers').set('Authorization', `Bearer ${caregiverToken}`).send({ elderId, ...nurse });
    expect(res.status).toBe(409);
  });
});
