import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { WearablesService } from '../src/modules/wearables/wearables.service';
import { buildTestApp } from './helpers/buildTestApp';

type App = import('express').Express;
const auth = (t: string) => ({ Authorization: `Bearer ${t}` });

async function setup(app: App) {
  const reg = (email: string, role: string, fullName: string) => request(app).post('/api/auth/register').send({ email, password: 'correct-horse-1', role, fullName });
  const e = await reg('elder@example.com', 'ELDER', 'Rose');
  const c = await reg('caregiver@example.com', 'CAREGIVER', 'Alex');
  const s = await reg('stranger@example.com', 'CAREGIVER', 'Sam');
  const inv = await request(app).post('/api/family/links').set(auth(c.body.accessToken)).send({ email: 'elder@example.com' });
  await request(app).patch(`/api/family/links/${inv.body.link.id}/accept`).set(auth(e.body.accessToken)).send();
  return { elderId: e.body.user.id as string, et: e.body.accessToken as string, ct: c.body.accessToken as string, st: s.body.accessToken as string };
}

const minutesAgo = (m: number) => new Date(Date.now() - m * 60_000).toISOString();
const hr = (bpm: number, at: string, id?: string) => ({ metricType: 'HEART_RATE', value: bpm, unit: 'bpm', startTime: at, endTime: at, sourceName: 'Samsung Health', sourceDevice: 'Galaxy Watch', externalId: id });

async function connect(app: App, et: string, metrics = ['HEART_RATE', 'STEPS', 'SLEEP_SESSION']) {
  return request(app).post('/api/wearables/connect').set(auth(et)).send({ platform: 'HEALTH_CONNECT', grantedMetrics: metrics, consent: true });
}

describe('wearables: consent, sync and dedupe', () => {
  it('requires explicit consent to connect', async () => {
    const { app } = buildTestApp();
    const { et } = await setup(app);
    const res = await request(app).post('/api/wearables/connect').set(auth(et)).send({ platform: 'HEALTH_CONNECT', grantedMetrics: ['HEART_RATE'], consent: false });
    expect(res.status).toBe(400);
    expect((await connect(app, et)).status).toBe(200);
  });

  it('stores readings once (dedupe), rejects unauthorised/invalid ones, and keeps measurement and sync times separate', async () => {
    const { app } = buildTestApp();
    const { et } = await setup(app);
    await connect(app, et);
    const records = [
      hr(72, minutesAgo(30), 'hc-1'),
      hr(75, minutesAgo(10), 'hc-2'),
      { metricType: 'BLOOD_OXYGEN', value: 97, unit: '%', startTime: minutesAgo(5), endTime: minutesAgo(5) }, // not granted
      { metricType: 'HEART_RATE', value: 70, unit: 'beats', startTime: minutesAgo(5), endTime: minutesAgo(5) }, // wrong unit
      hr(80, new Date(Date.now() + 3_600_000).toISOString()), // future
    ];
    const first = await request(app).post('/api/wearables/sync').set(auth(et)).send({ platform: 'HEALTH_CONNECT', records });
    expect(first.status).toBe(200);
    expect(first.body).toMatchObject({ inserted: 2, duplicates: 0, rejected: 3 });
    expect(first.body.rejectedSamples.map((r: { reason: string }) => r.reason)).toEqual(['permission not granted for this metric', 'expected unit bpm', 'measured in the future']);

    const again = await request(app).post('/api/wearables/sync').set(auth(et)).send({ platform: 'HEALTH_CONNECT', records: records.slice(0, 2) });
    expect(again.body).toMatchObject({ inserted: 0, duplicates: 2 });

    const summary = await request(app).get('/api/wearables/summary').set(auth(et));
    expect(summary.body.latest.HEART_RATE).toMatchObject({ value: 75, source: 'Samsung Health' });
    expect(summary.body.latest.HEART_RATE.measuredAt).not.toBe(summary.body.lastSyncAt);
    expect(summary.body.connections[0]).toMatchObject({ lastSyncStatus: 'SUCCESS', sourceNames: ['Samsung Health'] });
    expect(summary.body.demoMode).toBe(false);
  });

  it("updates today's step total in place instead of adding it twice", async () => {
    const { app } = buildTestApp();
    const { et } = await setup(app);
    await connect(app, et);
    const total = (value: number) => ({ metricType: 'STEPS', value, unit: 'count', startTime: minutesAgo(120), endTime: minutesAgo(1), sourceName: 'Health Connect', aggregate: true });
    await request(app).post('/api/wearables/sync').set(auth(et)).send({ platform: 'HEALTH_CONNECT', records: [total(1200)] });
    const second = await request(app).post('/api/wearables/sync').set(auth(et)).send({ platform: 'HEALTH_CONNECT', records: [total(2600)] });
    expect(second.body).toMatchObject({ inserted: 0, updated: 1 });
    const summary = await request(app).get('/api/wearables/summary').set(auth(et));
    expect(summary.body.today.steps).toBe(2600);
    expect(summary.body.today.walkingMinutes).toBeNull(); // missing, not zero
    expect(summary.body.missingMetrics).toContain('BLOOD_OXYGEN');
  });

  it('after revoking, syncing stops but history is kept; failed syncs are recorded without moving the last-success time', async () => {
    const { app } = buildTestApp();
    const { et } = await setup(app);
    await connect(app, et);
    await request(app).post('/api/wearables/sync').set(auth(et)).send({ platform: 'HEALTH_CONNECT', records: [hr(70, minutesAgo(20), 'a')] });
    const okAt = (await request(app).get('/api/wearables/status').set(auth(et))).body.connections[0].lastSyncAt;

    const failed = await request(app).post('/api/wearables/sync-failure').set(auth(et)).send({ platform: 'HEALTH_CONNECT', error: 'Health Connect not available' });
    expect(failed.body.connection).toMatchObject({ lastSyncStatus: 'FAILED', lastSyncError: 'Health Connect not available', lastSyncAt: okAt });

    await request(app).post('/api/wearables/disconnect').set(auth(et)).send({ platform: 'HEALTH_CONNECT' });
    const blocked = await request(app).post('/api/wearables/sync').set(auth(et)).send({ platform: 'HEALTH_CONNECT', records: [hr(71, minutesAgo(5), 'b')] });
    expect(blocked.status).toBe(409);
    const history = await request(app).get('/api/wearables/metrics/HEART_RATE').set(auth(et));
    expect(history.body.records).toHaveLength(1);
  });
});

describe('wearables: caregiver access', () => {
  it('needs an ACCEPTED link AND the elder choosing to share; caregivers can never write', async () => {
    const { app } = buildTestApp();
    const { elderId, et, ct, st } = await setup(app);
    await connect(app, et);
    await request(app).post('/api/wearables/sync').set(auth(et)).send({ platform: 'HEALTH_CONNECT', records: [hr(70, minutesAgo(20), 'a')] });

    const notShared = await request(app).get(`/api/wearables/summary?elderId=${elderId}`).set(auth(ct));
    expect(notShared.status).toBe(403);
    expect(notShared.body.error.message).toMatch(/has not shared/);

    await request(app).put('/api/wearables/sharing').set(auth(et)).send({ shareWithCaregivers: true });
    const shared = await request(app).get(`/api/wearables/summary?elderId=${elderId}`).set(auth(ct));
    expect(shared.status).toBe(200);
    expect(shared.body.latest.HEART_RATE.value).toBe(70);

    expect((await request(app).get(`/api/wearables/summary?elderId=${elderId}`).set(auth(st))).status).toBe(403);
    expect((await request(app).post('/api/wearables/sync').set(auth(ct)).send({ platform: 'HEALTH_CONNECT', records: [] })).status).toBe(403);
    expect((await request(app).put('/api/wearables/sharing').set(auth(ct)).send({ shareWithCaregivers: true })).status).toBe(403);
  });
});

describe('wearables: demo mode is separate from real data', () => {
  it('demo routes do not exist outside demo mode, and demo records are never read there', async () => {
    const { app, wearables } = buildTestApp();
    const { elderId, et } = await setup(app);
    expect((await request(app).post('/api/wearables/demo/connect').set(auth(et))).status).toBe(404);

    await wearables.saveRecords([
      { elderId, origin: 'DEMO', platform: 'DEMO', metricType: 'HEART_RATE', value: 99, unit: 'bpm', startTime: new Date(minutesAgo(5)), endTime: new Date(minutesAgo(5)), sourceName: 'x', sourceDevice: null, externalId: null, dedupeKey: 'd', metadata: null, syncedAt: new Date(), replaceExisting: false },
    ]);
    const summary = await request(app).get('/api/wearables/summary').set(auth(et));
    expect(summary.body.latest.HEART_RATE).toBeUndefined();
  });

  it('in demo mode: labelled synthetic data, real sync disabled, real records never shown', async () => {
    const { app, wearables } = buildTestApp({ wearableDemoMode: true });
    const { elderId, et, ct } = await setup(app);

    const connected = await request(app).post('/api/wearables/demo/connect').set(auth(et));
    expect(connected.status).toBe(200);
    expect(connected.body.demoLabel).toBe('DEMO DATA – NOT REAL HEALTH READINGS');
    expect(connected.body.inserted).toBeGreaterThan(1000);

    expect((await connect(app, et)).status).toBe(409);
    expect((await request(app).post('/api/wearables/sync').set(auth(et)).send({ platform: 'HEALTH_CONNECT', records: [hr(70, minutesAgo(5))] })).status).toBe(409);

    await wearables.saveRecords([
      { elderId, origin: 'REAL', platform: 'HEALTH_CONNECT', metricType: 'BLOOD_GLUCOSE', value: 110, unit: 'mg/dL', startTime: new Date(minutesAgo(5)), endTime: new Date(minutesAgo(5)), sourceName: 'x', sourceDevice: null, externalId: 'r', dedupeKey: 'r', metadata: null, syncedAt: new Date(), replaceExisting: false },
    ]);
    const summary = await request(app).get('/api/wearables/summary?days=30').set(auth(et));
    expect(summary.body).toMatchObject({ demoMode: true, demoLabel: 'DEMO DATA – NOT REAL HEALTH READINGS' });
    expect(summary.body.latest.HEART_RATE.source).toBe('SathiAI Demo Watch (synthetic)');
    // The real glucose reading is never mixed into demo mode: only the synthetic one shows.
    expect(summary.body.latest.BLOOD_GLUCOSE.source).toBe('SathiAI Demo Watch (synthetic)');
    expect(summary.body.latest.BLOOD_GLUCOSE.value).not.toBe(110);
    expect(summary.body.daily).toHaveLength(30);
    expect(summary.body.lastSleep.stages.deep).toBeGreaterThan(0);

    // Reload is idempotent; reset clears only DEMO rows.
    const reload = await request(app).post('/api/wearables/demo/reload').set(auth(et)).send({});
    expect(reload.body.inserted).toBe(0);
    const reset = await request(app).post('/api/wearables/demo/reload').set(auth(et)).send({ reset: true });
    expect(reset.body.removed).toBeGreaterThan(1000);
    expect([...wearables.records.values()].some((r) => r.origin === 'REAL')).toBe(true);

    // The caregiver sees the same demo data once the elder shares it.
    await request(app).put('/api/wearables/sharing').set(auth(et)).send({ shareWithCaregivers: true });
    const cg = await request(app).get(`/api/wearables/summary?elderId=${elderId}`).set(auth(ct));
    expect(cg.body.demoMode).toBe(true);
    expect(cg.body.latest.HEART_RATE.value).toBe(summary.body.latest.HEART_RATE.value);
  });
});

describe('wearables: demo data loads by itself', () => {
  it('is stored once on first read, tops up, and respects a disconnect', async () => {
    const { wearables } = buildTestApp({ wearableDemoMode: true });
    let now = new Date('2026-12-01T06:30:00Z');
    const service = new WearablesService({ repo: wearables, family: {} as never, audit: { log: async () => undefined } as never, demoMode: true, now: () => now });

    // The app asks for status and summary together: one load.
    const [status, summary] = await Promise.all([service.status('e1'), service.summary('e1', 7)]);
    expect(status.connections).toMatchObject([{ platform: 'DEMO', status: 'CONNECTED' }]);
    expect(summary.latest.HEART_RATE?.source).toBe('SathiAI Demo Watch (synthetic)');
    const stored = wearables.records.size;
    expect(stored).toBeGreaterThan(1000);
    expect([...wearables.records.values()].every((r) => r.origin === 'DEMO')).toBe(true);
    const steps = (s: typeof summary) => s.daily.find((d) => d.date === '2026-12-01')?.steps ?? 0;

    // Three days later the partial day is completed and the new days are added.
    now = new Date('2026-12-04T06:30:00Z');
    const later = await service.summary('e1', 7);
    expect(wearables.records.size).toBeGreaterThan(stored);
    expect(steps(later)).toBeGreaterThan(steps(summary));
    expect(later.daily.at(-1)?.steps).toBeGreaterThan(0);

    await service.disconnect('e1', 'DEMO');
    now = new Date('2026-12-06T06:30:00Z');
    const size = wearables.records.size;
    expect((await service.status('e1')).connections[0]?.status).not.toBe('CONNECTED');
    expect(wearables.records.size).toBe(size);
  });

  it('never happens outside demo mode', async () => {
    const { app, wearables } = buildTestApp();
    const { et } = await setup(app);
    await request(app).get('/api/wearables/summary').set(auth(et));
    expect(wearables.records.size).toBe(0);
  });
});

describe('wearables: voice questions', () => {
  it('answers from the elder’s own records', async () => {
    const { app } = buildTestApp({ wearableDemoMode: true });
    const { et } = await setup(app);
    await request(app).post('/api/wearables/demo/connect').set(auth(et));
    const steps = await request(app).post('/api/voice/process').set(auth(et)).send({ transcript: 'How many steps did I walk today?' });
    expect(steps.body.response).toMatch(/^This is demo data, not a real reading\. You've walked [\d,]+ steps today/);
    const heart = await request(app).post('/api/voice/process').set(auth(et)).send({ transcript: 'show my heart rate history' });
    expect(heart.body.response).toMatch(/contact your doctor/);
    expect(heart.body.action).toBeNull();
  });
});
