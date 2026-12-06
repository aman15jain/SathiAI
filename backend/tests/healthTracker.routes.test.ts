import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { buildTestApp } from './helpers/buildTestApp';
import type { InMemoryWearablesRepository } from './fakes/inMemoryWearables';

type App = import('express').Express;
const auth = (t: string) => ({ Authorization: `Bearer ${t}` });

async function setup(app: App) {
  const reg = (email: string, role: string, fullName: string) => request(app).post('/api/auth/register').send({ email, password: 'correct-horse-1', role, fullName });
  const e = await reg('elder@example.com', 'ELDER', 'Rose');
  const c = await reg('caregiver@example.com', 'CAREGIVER', 'Alex');
  const s = await reg('stranger@example.com', 'CAREGIVER', 'Sam');
  const inv = await request(app).post('/api/family/links').set(auth(c.body.accessToken)).send({ email: 'elder@example.com' });
  await request(app).patch(`/api/family/links/${inv.body.link.id}/accept`).set(auth(e.body.accessToken)).send();
  return {
    elderId: e.body.user.id as string,
    caregiverId: c.body.user.id as string,
    et: e.body.accessToken as string,
    ct: c.body.accessToken as string,
    st: s.body.accessToken as string,
  };
}

const minutesAgo = (m: number) => new Date(Date.now() - m * 60_000);
const share = (app: App, et: string) => request(app).put('/api/wearables/sharing').set(auth(et)).send({ shareWithCaregivers: true });
const add = (app: App, token: string, body: Record<string, unknown>, elderId?: string) =>
  request(app)
    .post(`/api/health-tracker/logs${elderId ? `?elderId=${elderId}` : ''}`)
    .set(auth(token))
    .send({ measuredAt: minutesAgo(10).toISOString(), ...body });

function deviceRow(repo: InMemoryWearablesRepository, elderId: string, metricType: string, value: number, unit: string, at: Date, origin: 'REAL' | 'DEMO' = 'REAL') {
  return repo.saveRecords([
    {
      elderId,
      origin,
      platform: origin === 'DEMO' ? 'DEMO' : 'HEALTH_CONNECT',
      metricType,
      value,
      unit,
      startTime: at,
      endTime: at,
      sourceName: origin === 'DEMO' ? 'SathiAI Demo Watch (synthetic)' : 'Omron Connect',
      sourceDevice: null,
      externalId: `${metricType}-${at.toISOString()}`,
      dedupeKey: `${metricType}-${at.toISOString()}-${origin}`,
      metadata: null,
      syncedAt: new Date(),
      replaceExisting: false,
    },
  ]);
}

describe('health tracker: elder records their own readings', () => {
  it('adds readings, shows them on the cards, trends and logs, and labels the source', async () => {
    const { app, audit } = buildTestApp();
    const { et } = await setup(app);
    await request(app).put('/api/medication-safety/health-profile').set(auth(et)).send({ dateOfBirth: '1950-01-01' });

    const bp = await add(app, et, { kind: 'BLOOD_PRESSURE', systolic: 128, diastolic: 82, note: ' after walk ' });
    expect(bp.status).toBe(201);
    expect(bp.body.log).toMatchObject({ kind: 'BLOOD_PRESSURE', systolic: 128, diastolic: 82, unit: 'mmHg', source: 'MANUAL', note: 'after walk', editable: true });
    expect(bp.body.log.enteredBy).toMatchObject({ role: 'ELDER' });
    await add(app, et, { kind: 'BLOOD_GLUCOSE', value: 104, measuredAt: minutesAgo(5).toISOString() });
    await add(app, et, { kind: 'BODY_TEMPERATURE', value: 36.94, measuredAt: minutesAgo(4).toISOString() });
    await add(app, et, { kind: 'HEART_RATE', value: 74, measuredAt: minutesAgo(3).toISOString() });

    const overview = await request(app).get('/api/health-tracker/overview').set(auth(et));
    expect(overview.status).toBe(200);
    expect(overview.body.elder).toMatchObject({ name: 'Rose' });
    expect(overview.body.elder.age).toBeGreaterThanOrEqual(76);
    expect(overview.body.access).toMatchObject({ canView: true, canAdd: true, reason: null });
    expect(overview.body.vitals.bloodPressure).toMatchObject({ systolic: 128, diastolic: 82, source: 'MANUAL' });
    expect(overview.body.vitals.bloodGlucose).toMatchObject({ value: 104, unit: 'mg/dL' });
    expect(overview.body.vitals.bodyTemperature).toMatchObject({ value: 36.94, unit: '°C' });
    expect(overview.body.vitals.heartRate).toMatchObject({ value: 74, unit: 'bpm' });
    expect(overview.body.vitals.bloodOxygen).toBeNull();
    // No classification anywhere in the payload.
    expect(JSON.stringify(overview.body)).not.toMatch(/normal|abnormal|status/i);

    const bpTrend = overview.body.trends.bloodPressure as { date: string; systolic: number | null }[];
    expect(bpTrend).toHaveLength(7);
    expect(bpTrend[6]).toMatchObject({ systolic: 128, diastolic: 82 });
    expect(bpTrend[0]!.systolic).toBeNull(); // a gap, never 0

    const month = await request(app).get('/api/health-tracker/overview?days=30').set(auth(et));
    expect(month.body.trends.heartRate).toHaveLength(30);
    expect((await request(app).get('/api/health-tracker/overview?days=14').set(auth(et))).status).toBe(400);

    const logs = await request(app).get('/api/health-tracker/logs').set(auth(et));
    expect(logs.body.logs.map((l: { kind: string }) => l.kind)).toEqual(['HEART_RATE', 'BODY_TEMPERATURE', 'BLOOD_GLUCOSE', 'BLOOD_PRESSURE']);
    expect(logs.body.hasMore).toBe(false);
    const page = await request(app).get('/api/health-tracker/logs?limit=2').set(auth(et));
    expect(page.body).toMatchObject({ hasMore: true });
    const next = await request(app).get(`/api/health-tracker/logs?limit=2&before=${encodeURIComponent(page.body.logs[1].measuredAt)}`).set(auth(et));
    expect(next.body.logs.map((l: { kind: string }) => l.kind)).toEqual(['BLOOD_GLUCOSE', 'BLOOD_PRESSURE']);

    expect(audit.entries.filter((a) => a.action === 'HEALTH_RECORD_ADDED')).toHaveLength(4);
  });

  it('edits and deletes an entry (both blood pressure rows together)', async () => {
    const { app, audit, wearables } = buildTestApp();
    const { et } = await setup(app);
    const created = (await add(app, et, { kind: 'BLOOD_PRESSURE', systolic: 140, diastolic: 90 })).body.log;

    const edited = await request(app).patch(`/api/health-tracker/logs/${created.id}`).set(auth(et)).send({ systolic: 135, note: 'rechecked' });
    expect(edited.status).toBe(200);
    expect(edited.body.log).toMatchObject({ id: created.id, systolic: 135, diastolic: 90, note: 'rechecked', measuredAt: created.measuredAt });

    const bad = await request(app).patch(`/api/health-tracker/logs/${created.id}`).set(auth(et)).send({ diastolic: 150 });
    expect(bad.status).toBe(400);
    expect(bad.body.error.message).toMatch(/higher than the bottom/);

    expect((await request(app).delete(`/api/health-tracker/logs/${created.id}`).set(auth(et))).status).toBe(200);
    expect([...wearables.records.values()].filter((r) => r.platform === 'MANUAL')).toHaveLength(0);
    expect((await request(app).delete(`/api/health-tracker/logs/${created.id}`).set(auth(et))).status).toBe(404);
    expect(audit.entries.map((a) => a.action)).toEqual(expect.arrayContaining(['HEALTH_RECORD_UPDATED', 'HEALTH_RECORD_DELETED']));
  });

  it('rejects typing mistakes, future times and missing values with plain messages', async () => {
    const { app } = buildTestApp();
    const { et } = await setup(app);
    const cases: [Record<string, unknown>, RegExp][] = [
      [{ kind: 'BLOOD_PRESSURE', systolic: 1200, diastolic: 80 }, /systolic/],
      [{ kind: 'BLOOD_PRESSURE', systolic: 80, diastolic: 90 }, /higher than the bottom/],
      [{ kind: 'BLOOD_GLUCOSE', value: 2000 }, /between 20 and 600 mg\/dL/],
      [{ kind: 'BODY_TEMPERATURE', value: 98.6 }, /between 30 and 45/], // must be sent in °C
      [{ kind: 'HEART_RATE' }, /check the value/],
      [{ kind: 'HEART_RATE', value: 70, measuredAt: new Date(Date.now() + 3_600_000).toISOString() }, /future/],
      [{ kind: 'HEART_RATE', value: 70, measuredAt: new Date(Date.now() - 400 * 86_400_000).toISOString() }, /older than a year/],
    ];
    for (const [body, message] of cases) {
      const res = await add(app, et, body);
      expect(res.status, JSON.stringify(body)).toBe(400);
      expect(res.body.error.message).toMatch(message);
    }
    expect((await add(app, et, { kind: 'WEIGHT', value: 60 })).status).toBe(400);
  });
});

describe('health tracker: caregivers', () => {
  it('needs an accepted link and the elder sharing; can add, and change only their own entries', async () => {
    const { app, audit } = buildTestApp();
    const { elderId, caregiverId, et, ct, st } = await setup(app);
    const elderEntry = (await add(app, et, { kind: 'BLOOD_GLUCOSE', value: 98 })).body.log;

    const hidden = await request(app).get(`/api/health-tracker/overview?elderId=${elderId}`).set(auth(ct));
    expect(hidden.status).toBe(200);
    expect(hidden.body).toMatchObject({ access: { canView: false, canAdd: false, reason: 'NOT_SHARED' }, vitals: null, trends: null, smartwatch: null });
    expect(hidden.body.elder.name).toBe('Rose');
    expect((await request(app).get(`/api/health-tracker/logs?elderId=${elderId}`).set(auth(ct))).status).toBe(403);
    expect((await add(app, ct, { kind: 'HEART_RATE', value: 70 }, elderId)).status).toBe(403);

    expect((await request(app).get(`/api/health-tracker/overview?elderId=${elderId}`).set(auth(st))).status).toBe(403);
    expect((await request(app).get('/api/health-tracker/overview').set(auth(ct))).status).toBe(400);

    await share(app, et);
    const mine = await add(app, ct, { kind: 'HEART_RATE', value: 70 }, elderId);
    expect(mine.status).toBe(201);
    expect(mine.body.log).toMatchObject({ editable: true, enteredBy: { id: caregiverId, name: 'Alex', role: 'CAREGIVER' } });

    const logs = await request(app).get(`/api/health-tracker/logs?elderId=${elderId}`).set(auth(ct));
    const byId = Object.fromEntries(logs.body.logs.map((l: { id: string; editable: boolean }) => [l.id, l.editable]));
    expect(byId).toEqual({ [elderEntry.id]: false, [mine.body.log.id]: true });

    expect((await request(app).patch(`/api/health-tracker/logs/${elderEntry.id}?elderId=${elderId}`).set(auth(ct)).send({ value: 120 })).status).toBe(403);
    expect((await request(app).delete(`/api/health-tracker/logs/${elderEntry.id}?elderId=${elderId}`).set(auth(ct))).status).toBe(403);
    expect((await request(app).patch(`/api/health-tracker/logs/${mine.body.log.id}?elderId=${elderId}`).set(auth(ct)).send({ value: 72 })).body.log.value).toBe(72);

    // The elder can change anyone's entry on their own record.
    const elderView = await request(app).get('/api/health-tracker/logs').set(auth(et));
    expect(elderView.body.logs.every((l: { editable: boolean }) => l.editable)).toBe(true);
    expect((await request(app).delete(`/api/health-tracker/logs/${mine.body.log.id}`).set(auth(et))).status).toBe(200);
    expect(audit.entries.find((a) => a.action === 'HEALTH_RECORD_DELETED')).toMatchObject({ actorId: elderId });

    // An elder cannot reach another elder's record.
    expect((await request(app).get(`/api/health-tracker/overview?elderId=${caregiverId}`).set(auth(et))).status).toBe(403);
  });
});

describe('health tracker: devices', () => {
  it('merges device and hand-typed readings; device readings are listed but never editable', async () => {
    const { app, wearables } = buildTestApp();
    const { elderId, et } = await setup(app);
    const bpAt = minutesAgo(2);
    await deviceRow(wearables, elderId, 'BLOOD_PRESSURE_SYSTOLIC', 122, 'mmHg', bpAt);
    await deviceRow(wearables, elderId, 'BLOOD_PRESSURE_DIASTOLIC', 79, 'mmHg', bpAt);
    await deviceRow(wearables, elderId, 'HEART_RATE', 66, 'bpm', minutesAgo(1));
    await deviceRow(wearables, elderId, 'BLOOD_OXYGEN', 97, '%', minutesAgo(1));
    await add(app, et, { kind: 'BLOOD_PRESSURE', systolic: 130, diastolic: 85, measuredAt: minutesAgo(30).toISOString() });

    const overview = (await request(app).get('/api/health-tracker/overview').set(auth(et))).body;
    expect(overview.vitals.bloodPressure).toMatchObject({ systolic: 122, diastolic: 79, source: 'DEVICE', sourceName: 'Omron Connect' });
    expect(overview.smartwatch).toMatchObject({ heartRate: { value: 66, source: 'DEVICE' }, bloodOxygen: { value: 97 }, steps: null, sleepMinutes: null });
    expect(overview.trends.bloodPressure[6]).toMatchObject({ systolic: 126, diastolic: 82 });

    const logs = (await request(app).get('/api/health-tracker/logs').set(auth(et))).body.logs;
    expect(logs).toHaveLength(2); // the watch's heart rate and SpO2 are not spot logs
    expect(logs[0]).toMatchObject({ kind: 'BLOOD_PRESSURE', systolic: 122, source: 'DEVICE', editable: false, enteredBy: null });
    expect((await request(app).patch(`/api/health-tracker/logs/${logs[0].id}`).set(auth(et)).send({ systolic: 100 })).status).toBe(403);
    expect((await request(app).delete(`/api/health-tracker/logs/${logs[0].id}`).set(auth(et))).status).toBe(403);
  });

  it('in demo mode shows the labelled demo watch plus hand-typed readings, never real device rows', async () => {
    const { app, wearables } = buildTestApp({ wearableDemoMode: true });
    const { elderId, et } = await setup(app);
    await deviceRow(wearables, elderId, 'HEART_RATE', 150, 'bpm', minutesAgo(1), 'REAL');
    await deviceRow(wearables, elderId, 'HEART_RATE', 71, 'bpm', new Date(), 'DEMO');
    await add(app, et, { kind: 'BLOOD_GLUCOSE', value: 101 });

    const overview = (await request(app).get('/api/health-tracker/overview').set(auth(et))).body;
    expect(overview).toMatchObject({ demoMode: true, demoLabel: 'DEMO DATA – NOT REAL HEALTH READINGS' });
    expect(overview.vitals.heartRate).toMatchObject({ value: 71, source: 'DEMO' });
    expect(overview.vitals.bloodGlucose).toMatchObject({ value: 101, source: 'MANUAL' });
    expect(overview.smartwatch.heartRate).toMatchObject({ value: 71, source: 'DEMO' });
    // The demo watch connects and loads its data by itself.
    expect(overview.wearable.connected).toBe(true);
  });
});
