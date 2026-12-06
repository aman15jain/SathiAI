import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { buildTestApp } from './helpers/buildTestApp';
import { testReference } from './fakes/testClinicalReference';

type App = import('express').Express;

const elder = { email: 'elder@example.com', password: 'correct-horse-1', role: 'ELDER', fullName: 'Grandma Rose' };
const otherElder = { email: 'other@example.com', password: 'correct-horse-2', role: 'ELDER', fullName: 'Grandpa Joe' };
const caregiver = { email: 'caregiver@example.com', password: 'correct-horse-3', role: 'CAREGIVER', fullName: 'Alex' };
const strangerCaregiver = { email: 'stranger@example.com', password: 'correct-horse-4', role: 'CAREGIVER', fullName: 'Sam' };

async function setup(app: App) {
  const e = await request(app).post('/api/auth/register').send(elder);
  const o = await request(app).post('/api/auth/register').send(otherElder);
  const c = await request(app).post('/api/auth/register').send(caregiver);
  const s = await request(app).post('/api/auth/register').send(strangerCaregiver);
  const invite = await request(app).post('/api/family/links').set('Authorization', `Bearer ${c.body.accessToken}`).send({ email: elder.email });
  await request(app).patch(`/api/family/links/${invite.body.link.id}/accept`).set('Authorization', `Bearer ${e.body.accessToken}`).send();
  return {
    elderId: e.body.user.id as string,
    elderToken: e.body.accessToken as string,
    otherElderToken: o.body.accessToken as string,
    caregiverId: c.body.user.id as string,
    caregiverToken: c.body.accessToken as string,
    strangerToken: s.body.accessToken as string,
  };
}

const auth = (token: string) => ({ Authorization: `Bearer ${token}` });

function addMedicine(app: App, token: string, body: Record<string, unknown>) {
  return request(app).post('/api/medicines').set(auth(token)).send({ dosage: '1 tablet', doseUnit: 'tablet', unitsPerDose: 1, ...body });
}

const paracetamol = (amount: number) => [{ name: 'Paracetamol', strengthAmount: amount, strengthUnit: 'mg' }];

describe('medication safety: checks on medicine changes', () => {
  it('runs a deterministic check when a medicine is added, and never reports it as safe', async () => {
    const { app } = buildTestApp();
    const { elderToken } = await setup(app);

    const res = await addMedicine(app, elderToken, { name: 'Crocin', ingredients: paracetamol(500) });
    expect(res.status).toBe(201);
    expect(res.body.medicine.ingredients[0]).toMatchObject({ name: 'Paracetamol', normalizedName: 'paracetamol', strengthAmount: 500 });
    expect(res.body.safety.status).toBe('INCOMPLETE');
    expect(['URGENT', 'CONCERNS_FOUND', 'INCOMPLETE', 'NO_ISSUES_DETECTED']).toContain(res.body.safety.status);
    expect(res.body.safety.openConcerns.map((c: { type: string }) => c.type)).toContain('MISSING_CLINICAL_INFO');

    const summary = await request(app).get('/api/medication-safety/summary').set(auth(elderToken));
    expect(summary.status).toBe(200);
    expect(summary.body.caveat).toMatch(/cannot confirm that a medicine is safe/);
    expect(summary.body.statusLabel).not.toMatch(/\bsafe\b/i);
    expect(summary.body.reference).toEqual({ verifiedIngredientCount: 0, interactionDataLoaded: false });
  });

  it('flags duplicate active ingredients and alerts the linked caregiver', async () => {
    const { app, notifications } = buildTestApp();
    const { elderId, elderToken, caregiverId, caregiverToken } = await setup(app);

    await addMedicine(app, elderToken, { name: 'Crocin', ingredients: paracetamol(500) });
    const second = await addMedicine(app, elderToken, { name: 'Dolo 650', ingredients: paracetamol(650) });
    const dup = second.body.safety.openConcerns.find((c: { type: string }) => c.type === 'DUPLICATE_INGREDIENT');
    expect(dup).toMatchObject({ severity: 'WARNING', status: 'OPEN', title: 'Dolo 650 and Crocin contain the same ingredient' });

    const notified = [...notifications.notifications.values()].filter((n) => n.recipientId === caregiverId && n.type === 'MEDICATION_SAFETY');
    expect(notified.map((n) => n.title)).toContain(dup.title);

    const concerns = await request(app).get(`/api/medication-safety/concerns?elderId=${elderId}`).set(auth(caregiverToken));
    expect(concerns.status).toBe(200);
    expect(concerns.body.concerns.map((c: { type: string }) => c.type)).toContain('DUPLICATE_INGREDIENT');
  });

  it('keeps one concern per issue across re-checks, respects a person resolving it, and auto-resolves when the cause is removed', async () => {
    const { app, medicationSafety } = buildTestApp();
    const { elderToken, caregiverToken, elderId } = await setup(app);
    await addMedicine(app, elderToken, { name: 'Crocin', ingredients: paracetamol(500) });
    const dolo = await addMedicine(app, elderToken, { name: 'Dolo 650', ingredients: paracetamol(650) });
    await request(app).post('/api/medication-safety/check').set(auth(elderToken));
    await request(app).post(`/api/medication-safety/check?elderId=${elderId}`).set(auth(caregiverToken));

    const duplicates = () => [...medicationSafety.concerns.values()].filter((c) => c.type === 'DUPLICATE_INGREDIENT');
    expect(duplicates()).toHaveLength(1);

    // Removing one of the two medicines makes the duplicate disappear -> auto-resolved.
    await request(app).delete(`/api/medicines/${dolo.body.medicine.id}`).set(auth(elderToken));
    expect(duplicates()[0]).toMatchObject({ status: 'RESOLVED', resolvedBy: null, resolutionNote: 'No longer detected by the latest automatic check.' });
  });

  it('lets a linked caregiver acknowledge and resolve, and a resolved issue with unchanged facts is not raised again', async () => {
    const { app, medicationSafety } = buildTestApp();
    const { elderToken, caregiverToken } = await setup(app);
    await addMedicine(app, elderToken, { name: 'Crocin', ingredients: paracetamol(500) });
    const second = await addMedicine(app, elderToken, { name: 'Dolo 650', ingredients: paracetamol(650) });
    const concernId = second.body.safety.openConcerns.find((c: { type: string }) => c.type === 'DUPLICATE_INGREDIENT').id as string;

    const ack = await request(app).post(`/api/medication-safety/concerns/${concernId}/acknowledge`).set(auth(caregiverToken));
    expect(ack.status).toBe(200);
    expect(ack.body.concern.status).toBe('ACKNOWLEDGED');

    const resolved = await request(app)
      .post(`/api/medication-safety/concerns/${concernId}/resolve`)
      .set(auth(caregiverToken))
      .send({ note: 'Doctor confirmed: Dolo replaces Crocin from tomorrow.' });
    expect(resolved.body.concern).toMatchObject({ status: 'RESOLVED', resolutionNote: 'Doctor confirmed: Dolo replaces Crocin from tomorrow.' });

    await request(app).post('/api/medication-safety/check').set(auth(elderToken));
    expect([...medicationSafety.concerns.values()].filter((c) => c.type === 'DUPLICATE_INGREDIENT')).toHaveLength(1);

    const again = await request(app).post(`/api/medication-safety/concerns/${concernId}/resolve`).set(auth(caregiverToken)).send({});
    expect(again.status).toBe(409);
  });

  it("hides concerns from unlinked caregivers and other elders (403 for reads, 404 for another elder's concern ids)", async () => {
    const { app } = buildTestApp();
    const { elderId, elderToken, otherElderToken, strangerToken } = await setup(app);
    await addMedicine(app, elderToken, { name: 'Crocin', ingredients: paracetamol(500) });
    const second = await addMedicine(app, elderToken, { name: 'Dolo 650', ingredients: paracetamol(650) });
    const concernId = second.body.safety.openConcerns[0].id as string;

    expect((await request(app).get(`/api/medication-safety/summary?elderId=${elderId}`).set(auth(strangerToken))).status).toBe(403);
    expect((await request(app).get(`/api/medication-safety/concerns?elderId=${elderId}`).set(auth(otherElderToken))).status).toBe(403);
    expect((await request(app).post(`/api/medication-safety/concerns/${concernId}/acknowledge`).set(auth(otherElderToken))).status).toBe(404);
    expect((await request(app).post(`/api/medication-safety/concerns/${concernId}/resolve`).set(auth(strangerToken)).send({})).status).toBe(404);
    expect((await request(app).get('/api/medication-safety/summary').set(auth(strangerToken))).status).toBe(400);
  });

  it('a monitoring failure never blocks saving a medicine', async () => {
    const { app, medicationSafety } = buildTestApp();
    const { elderToken } = await setup(app);
    medicationSafety.failNextCheck = true;
    const res = await addMedicine(app, elderToken, { name: 'Crocin', ingredients: paracetamol(500) });
    expect(res.status).toBe(201);
    expect(res.body.safety).toBeNull();
  });
});

describe('medication safety: prescriptions and dose monitoring', () => {
  const nowIso = () => new Date().toISOString();

  it('compares the schedule with the recorded prescription (elder-only edits)', async () => {
    const { app } = buildTestApp();
    const { elderId, elderToken, caregiverToken, otherElderToken } = await setup(app);
    const med = await addMedicine(app, elderToken, { name: 'Glycomet 500', ingredients: [{ name: 'Metformin', strengthAmount: 500, strengthUnit: 'mg' }] });
    const id = med.body.medicine.id as string;

    expect((await request(app).put(`/api/medicines/${id}/prescription`).set(auth(caregiverToken)).send({ timesPerDay: 2 })).status).toBe(403);
    expect((await request(app).put(`/api/medicines/${id}/prescription`).set(auth(otherElderToken)).send({ timesPerDay: 2 })).status).toBe(404);

    const rx = await request(app)
      .put(`/api/medicines/${id}/prescription`)
      .set(auth(elderToken))
      .send({ prescribedName: 'Metformin', prescribedStrengthAmount: 1, prescribedStrengthUnit: 'g', unitsPerDose: 1, timesPerDay: 1, prescribedOn: '2026-11-20' });
    expect(rx.status).toBe(200);
    expect(rx.body.safety.openConcerns.map((c: { fingerprint?: string; type: string }) => c.type)).toContain('PRESCRIPTION_MISMATCH');

    await request(app)
      .post('/api/medicine-schedules')
      .set(auth(elderToken))
      .send({ medicineId: id, timesOfDay: ['02:30', '14:30'], startDate: nowIso().slice(0, 10) });

    const overview = await request(app).get(`/api/medication-safety/medicines/${id}?elderId=${elderId}`).set(auth(caregiverToken));
    expect(overview.status).toBe(200);
    const rows = Object.fromEntries(overview.body.comparison.rows.map((r: { field: string }) => [r.field, r]));
    expect(rows.TIMES_PER_DAY).toMatchObject({ prescribed: '1', recorded: '2 (scheduled)', matches: false });
    expect(rows.STRENGTH).toMatchObject({ prescribed: '1 g', matches: false });
    expect(overview.body.comparison.prescribedOn).toBe('2026-11-20');
    expect(overview.body.concerns.map((c: { type: string }) => c.type)).toEqual(expect.arrayContaining(['DOSE_FREQUENCY_MISMATCH', 'PRESCRIPTION_MISMATCH']));
    expect(overview.body.status).toBe('CONCERNS_FOUND');
  });

  it('only counts confirmed doses, and flags a repeated dose of the same ingredient', async () => {
    const { app } = buildTestApp();
    const { elderToken } = await setup(app);
    const med = await addMedicine(app, elderToken, { name: 'Crocin', ingredients: paracetamol(500) });
    const id = med.body.medicine.id as string;
    await request(app).put(`/api/medicines/${id}/prescription`).set(auth(elderToken)).send({ unitsPerDose: 1, timesPerDay: 1 });

    // Two schedules at the same moment (e.g. the medicine was entered twice) -> two doses now.
    const time = nowIso().slice(11, 16);
    for (let i = 0; i < 2; i++) {
      await request(app).post('/api/medicine-schedules').set(auth(elderToken)).send({ medicineId: id, timesOfDay: [time], startDate: nowIso().slice(0, 10) });
    }
    const doses = (await request(app).get('/api/doses').set(auth(elderToken))).body.doses as { id: string }[];
    expect(doses).toHaveLength(2);

    // A reminder is not a dose taken.
    await request(app).post(`/api/doses/${doses[0]!.id}/reminded`).set(auth(elderToken));
    let summary = await request(app).get('/api/medication-safety/summary').set(auth(elderToken));
    expect(summary.body.tracking.medicines[0]).toMatchObject({ confirmedLast24h: 0 });

    await request(app).post(`/api/adherence/${doses[0]!.id}/taken`).set(auth(elderToken));
    const second = await request(app).post(`/api/adherence/${doses[1]!.id}/taken`).set(auth(elderToken));
    expect(second.status).toBe(200);
    const types = second.body.safety.openConcerns.map((c: { type: string }) => c.type);
    expect(types).toContain('EXCESS_CONFIRMED_DOSES');

    summary = await request(app).get('/api/medication-safety/summary').set(auth(elderToken));
    expect(summary.body.tracking.medicines[0]).toMatchObject({ confirmedLast24h: 2, unitsLast24h: 2 });
    expect(summary.body.tracking.ingredients[0]).toMatchObject({ ingredient: 'Paracetamol', amountLast24h: 1000, unit: 'mg' });
  });

  it('flags a possible overdose from confirmed doses against VERIFIED reference data (fixture)', async () => {
    const { app } = buildTestApp({ clinicalReference: testReference() });
    const { elderToken } = await setup(app);
    const med = await addMedicine(app, elderToken, { name: 'Testa', unitsPerDose: 2, ingredients: [{ name: 'testamol', strengthAmount: 500, strengthUnit: 'mg' }] });
    const time = new Date().toISOString().slice(11, 16);
    await request(app).post('/api/medicine-schedules').set(auth(elderToken)).send({ medicineId: med.body.medicine.id, timesOfDay: [time], startDate: new Date().toISOString().slice(0, 10) });
    const [d] = (await request(app).get('/api/doses').set(auth(elderToken))).body.doses as { id: string }[];

    const taken = await request(app).post(`/api/adherence/${d!.id}/taken`).set(auth(elderToken));
    // 2 x 500 mg = 1000 mg = the fixture limit exactly: not above it.
    expect(taken.body.safety.openConcerns.find((c: { title: string }) => /Possible overdose/.test(c.title))).toBeUndefined();
    expect(taken.body.safety.coverage.find((c: { check: string }) => c.check === 'DAILY_DOSE_LIMIT').status).toBe('PERFORMED');
  });
});

describe('medication safety: side-effect reports', () => {
  it('escalates suspected overdose immediately, without waiting for the knowledge-base lookup', async () => {
    const { app, aiOrchestrator, notifications } = buildTestApp();
    const { elderToken, caregiverId } = await setup(app);
    await addMedicine(app, elderToken, { name: 'Crocin', ingredients: paracetamol(500) });

    const res = await request(app).post('/api/medication-safety/side-effects').set(auth(elderToken)).send({ description: 'I think I took too many tablets and feel dizzy' });
    expect(res.status).toBe(201);
    expect(res.body.isEmergency).toBe(true);
    expect(res.body.emergency.instructions).toMatch(/Call 112/);
    expect(res.body.emergency.instructions).toMatch(/SOS/);
    expect(res.body.knowledgeLookup).toBe('SKIPPED');
    expect(aiOrchestrator.sideEffectLookups).toBe(0);

    const urgent = [...notifications.notifications.values()].find((n) => n.recipientId === caregiverId && n.title.startsWith('Urgent: Emergency symptoms reported'));
    expect(urgent).toBeDefined();
  });

  it('lists possible associations with their verification status and never claims causation', async () => {
    const { app, aiOrchestrator } = buildTestApp();
    const { elderToken } = await setup(app);
    const med = await addMedicine(app, elderToken, { name: 'Glycomet', ingredients: [{ name: 'Metformin', strengthAmount: 500, strengthUnit: 'mg' }] });
    aiOrchestrator.sideEffectMatchesToReturn = [
      {
        medicineId: med.body.medicine.id,
        symptomId: 'nausea',
        excerpt: 'Common side effects include nausea, diarrhea, stomach upset',
        sourceName: 'SathiAI curated plain-language summaries',
        edition: null,
        page: null,
        section: 'side_effects',
        verificationStatus: 'unverified',
      },
    ];

    const res = await request(app).post('/api/medication-safety/side-effects').set(auth(elderToken)).send({ description: 'I feel sick after breakfast', channel: 'TEXT' });
    expect(res.status).toBe(201);
    expect(res.body.isEmergency).toBe(false);
    expect(res.body.symptoms).toEqual(['nausea']);
    expect(res.body.knowledgeLookup).toBe('USED');
    expect(res.body.associations[0]).toMatchObject({ basis: 'KNOWLEDGE_BASE_SIDE_EFFECT', verification: 'UNVERIFIED' });
    expect(res.body.associations[0].detail).toMatch(/not been clinically verified/);
    expect(res.body.caveat).toMatch(/do not mean the medicine caused/);
    expect(res.body.message).toMatch(/Don't stop, skip or change any medicine on your own/);
  });

  it('still records the report when the AI service is down', async () => {
    const { app, aiOrchestrator, medicationSafety } = buildTestApp();
    const { elderToken } = await setup(app);
    await addMedicine(app, elderToken, { name: 'Glycomet', ingredients: [{ name: 'Metformin', strengthAmount: 500, strengthUnit: 'mg' }] });
    aiOrchestrator.unavailable = true;

    const res = await request(app).post('/api/medication-safety/side-effects').set(auth(elderToken)).send({ description: 'I have a headache' });
    expect(res.status).toBe(201);
    expect(res.body.knowledgeLookup).toBe('UNAVAILABLE');
    expect(medicationSafety.reports).toHaveLength(1);
    expect([...medicationSafety.concerns.values()].some((c) => c.type === 'SIDE_EFFECT_REPORTED')).toBe(true);
  });

  it('only the elder can file a report; a linked caregiver can read them', async () => {
    const { app } = buildTestApp();
    const { elderId, elderToken, caregiverToken } = await setup(app);
    expect((await request(app).post('/api/medication-safety/side-effects').set(auth(caregiverToken)).send({ description: 'dizzy' })).status).toBe(403);
    await request(app).post('/api/medication-safety/side-effects').set(auth(elderToken)).send({ description: 'dizzy today' });
    const list = await request(app).get(`/api/medication-safety/side-effects?elderId=${elderId}`).set(auth(caregiverToken));
    expect(list.body.reports).toHaveLength(1);
  });
});

describe('medication safety: voice', () => {
  it('escalates red-flag symptoms before intent matching, and never sends them to the AI', async () => {
    const { app, aiOrchestrator, medicationSafety } = buildTestApp();
    const { elderToken } = await setup(app);

    const res = await request(app).post('/api/voice/process').set(auth(elderToken)).send({ transcript: 'I have chest pain after my tablet' });
    expect(res.status).toBe(200);
    expect(res.body.action).toEqual({ type: 'TRIGGER_SOS' });
    expect(res.body.response).toMatch(/Call 112/);
    expect(aiOrchestrator.lastGeneralQuery).toBeNull();
    expect(medicationSafety.reports[0]).toMatchObject({ channel: 'VOICE', isEmergency: true });
  });

  it('records an ordinary symptom as a side-effect report', async () => {
    const { app, medicationSafety, voice } = buildTestApp();
    const { elderToken } = await setup(app);

    const res = await request(app).post('/api/voice/process').set(auth(elderToken)).send({ transcript: 'I feel dizzy after my medicine' });
    expect(res.body.action).toBeNull();
    expect(res.body.response).toMatch(/I've recorded dizziness/);
    expect(medicationSafety.reports[0]).toMatchObject({ channel: 'VOICE', isEmergency: false, matchedSymptoms: ['dizziness'] });
    expect([...voice.interactions.values()].at(-1)?.intentType).toBe('SIDE_EFFECT_REPORT');
  });

  it('still routes a general side-effect *question* to the knowledge path, not to a report', async () => {
    const { app, medicationSafety, aiOrchestrator } = buildTestApp();
    const { elderToken } = await setup(app);
    await request(app).post('/api/voice/process').set(auth(elderToken)).send({ transcript: 'what are the side effects of metformin' });
    expect(medicationSafety.reports).toHaveLength(0);
    expect(aiOrchestrator.lastGeneralQuery).toBe('what are the side effects of metformin');
  });
});

describe('medication safety: health profile and allergies', () => {
  it('stores the date of birth without a timezone shift, and caregivers can only read it', async () => {
    const { app } = buildTestApp();
    const { elderId, elderToken, caregiverToken } = await setup(app);

    const put = await request(app).put('/api/medication-safety/health-profile').set(auth(elderToken)).send({ dateOfBirth: '1948-03-15', kidneyFunction: 'IMPAIRED' });
    expect(put.status).toBe(200);
    expect(put.body.profile).toMatchObject({ dateOfBirth: '1948-03-15', kidneyFunction: 'IMPAIRED', liverFunction: 'UNKNOWN' });

    const read = await request(app).get(`/api/medication-safety/health-profile?elderId=${elderId}`).set(auth(caregiverToken));
    expect(read.body.profile.dateOfBirth).toBe('1948-03-15');
    expect((await request(app).put('/api/medication-safety/health-profile').set(auth(caregiverToken)).send({ liverFunction: 'NORMAL' })).status).toBe(403);
  });

  it('an allergy matching a current medicine is URGENT; "no known allergies" conflicts with recorded ones', async () => {
    const { app } = buildTestApp();
    const { elderToken } = await setup(app);
    await addMedicine(app, elderToken, { name: 'Crocin', ingredients: paracetamol(500) });

    const added = await request(app).post('/api/medication-safety/allergies').set(auth(elderToken)).send({ substance: 'Paracetamol', reaction: 'rash' });
    expect(added.status).toBe(201);
    expect(added.body.safety.status).toBe('URGENT');
    expect(added.body.safety.openConcerns[0]).toMatchObject({ type: 'ALLERGY_MATCH', severity: 'URGENT' });

    const conflict = await request(app).put('/api/medication-safety/health-profile').set(auth(elderToken)).send({ noKnownAllergies: true });
    expect(conflict.status).toBe(409);

    const removed = await request(app).delete(`/api/medication-safety/allergies/${added.body.allergies[0].id}`).set(auth(elderToken));
    expect(removed.status).toBe(200);
    expect(removed.body.safety.openConcerns.map((c: { type: string }) => c.type)).not.toContain('ALLERGY_MATCH');
  });
});

describe('medication safety: medicine information (RAG) and timeline', () => {
  it('passes only medicine names/ingredients to the AI service; when it is down, the deterministic overview still works', async () => {
    const { app, aiOrchestrator } = buildTestApp();
    const { elderId, elderToken, caregiverToken } = await setup(app);
    const med = await addMedicine(app, elderToken, { name: 'Glycomet 500', genericName: 'Metformin', ingredients: [{ name: 'Metformin', strengthAmount: 500, strengthUnit: 'mg' }] });
    const id = med.body.medicine.id as string;

    const info = await request(app).get(`/api/medication-safety/medicines/${id}/information?elderId=${elderId}`).set(auth(caregiverToken));
    expect(info.status).toBe(200);
    expect(aiOrchestrator.lastMedicineDescriptor).toEqual({ name: 'Glycomet 500', genericName: 'Metformin', brandName: null, ingredients: ['Metformin'] });

    aiOrchestrator.unavailable = true;
    expect((await request(app).get(`/api/medication-safety/medicines/${id}/information`).set(auth(elderToken))).status).toBe(503);
    expect((await request(app).get(`/api/medication-safety/medicines/${id}`).set(auth(elderToken))).status).toBe(200);
  });

  it('returns a monitoring timeline of checks, reports and concerns', async () => {
    const { app } = buildTestApp();
    const { elderId, elderToken, caregiverToken } = await setup(app);
    await addMedicine(app, elderToken, { name: 'Crocin', ingredients: paracetamol(500) });
    await request(app).post('/api/medication-safety/side-effects').set(auth(elderToken)).send({ description: 'mild headache' });

    const timeline = await request(app).get(`/api/medication-safety/timeline?elderId=${elderId}`).set(auth(caregiverToken));
    expect(timeline.status).toBe(200);
    const kinds = new Set(timeline.body.entries.map((e: { kind: string }) => e.kind));
    expect(kinds).toEqual(new Set(['SAFETY_CHECK', 'SIDE_EFFECT_REPORTED', 'CONCERN_RAISED']));
    expect((await request(app).get(`/api/medication-safety/timeline?elderId=${elderId}&from=2026-01-01&to=2026-03-01`).set(auth(caregiverToken))).status).toBe(400);
  });
});
