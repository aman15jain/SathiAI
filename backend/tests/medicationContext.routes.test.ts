import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { MedicationSafetyService } from '../src/modules/medicationSafety/medicationSafety.service';
import { allergyMatches, triageSideEffect } from '../src/modules/medicationSafety/sideEffectTriage';
import { detectEmergency, extractSymptoms, isSideEffectStatement } from '../src/modules/medicationSafety/symptoms';
import { FamilyService } from '../src/modules/family/family.service';
import { NotificationsService } from '../src/modules/notifications/notifications.service';
import { buildTestApp } from './helpers/buildTestApp';

/** Phase 17: context-aware medication safety — escalation categories, elder/caregiver guidance,
 * the internal per-elder context for the AI service, chat routing and caregiver reminders. */

type App = import('express').Express;

const elder = { email: 'elder@example.com', password: 'correct-horse-1', role: 'ELDER', fullName: 'Grandma Rose' };
const otherElder = { email: 'other@example.com', password: 'correct-horse-2', role: 'ELDER', fullName: 'Grandpa Joe' };
const caregiver = { email: 'caregiver@example.com', password: 'correct-horse-3', role: 'CAREGIVER', fullName: 'Alex' };

async function setup(app: App) {
  const e = await request(app).post('/api/auth/register').send(elder);
  const o = await request(app).post('/api/auth/register').send(otherElder);
  const c = await request(app).post('/api/auth/register').send(caregiver);
  const invite = await request(app).post('/api/family/links').set('Authorization', `Bearer ${c.body.accessToken}`).send({ email: elder.email });
  await request(app).patch(`/api/family/links/${invite.body.link.id}/accept`).set('Authorization', `Bearer ${e.body.accessToken}`).send();
  return {
    elderId: e.body.user.id as string,
    elderToken: e.body.accessToken as string,
    otherElderId: o.body.user.id as string,
    otherElderToken: o.body.accessToken as string,
    caregiverId: c.body.user.id as string,
    caregiverToken: c.body.accessToken as string,
  };
}

const auth = (token: string) => ({ Authorization: `Bearer ${token}` });
const INTERNAL = { 'x-internal-api-key': 'test-internal-key' };

function addMedicine(app: App, token: string, body: Record<string, unknown>) {
  return request(app).post('/api/medicines').set(auth(token)).send({ dosage: '1 tablet', doseUnit: 'tablet', unitsPerDose: 1, ...body });
}

function report(app: App, token: string, description: string, language?: string) {
  return request(app).post('/api/medication-safety/side-effects').set(auth(token)).send({ description, channel: 'TEXT', ...(language ? { language } : {}) });
}

describe('side-effect escalation (deterministic triage)', () => {
  it('NON-URGENT follow-up: what to monitor, record and when to get help; never causal, never "stop"', async () => {
    const { app } = buildTestApp();
    const { elderToken } = await setup(app);
    await addMedicine(app, elderToken, { name: 'Glycomet', ingredients: [{ name: 'Metformin' }] });

    const res = await report(app, elderToken, 'I have a headache today');
    expect(res.status).toBe(201);
    expect(res.body.escalation).toMatchObject({ category: 'NON_URGENT_FOLLOW_UP', openSosConfirmation: false, protocol: { reviewStatus: 'PENDING_CLINICAL_REVIEW' } });
    expect(res.body.message).toMatch(/note when it started, how long it lasts/);
    expect(res.body.message).toMatch(/Call 112 straight away/);
    expect(res.body.message).toMatch(/Don't stop, skip or change any medicine on your own/);
    expect(res.body.message).not.toMatch(/caused by|because of your medicine|stop taking/i);
  });

  it('PROMPT medical review for dizziness (fall risk), with the reason stated', async () => {
    const { app } = buildTestApp();
    const { elderToken } = await setup(app);
    const res = await report(app, elderToken, 'I feel dizzy after my medicine');
    expect(res.body.escalation.category).toBe('PROMPT_MEDICAL_REVIEW');
    expect(res.body.escalation.reasons.join(' ')).toMatch(/fall/);
    expect(res.body.message).toMatch(/contact your doctor or pharmacist today/);
  });

  it('PROMPT review for a possible allergic reaction, and a recorded allergy matching a current medicine is named', async () => {
    const { app } = buildTestApp();
    const { elderToken } = await setup(app);
    await addMedicine(app, elderToken, { name: 'Amoxil', ingredients: [{ name: 'Amoxicillin' }] });
    await request(app).post('/api/medication-safety/allergies').set(auth(elderToken)).send({ substance: 'Amoxicillin', reaction: 'rash' });

    const res = await report(app, elderToken, 'I think I am having an allergic reaction, I have hives');
    expect(res.body.isEmergency).toBe(false);
    expect(res.body.escalation.category).toBe('PROMPT_MEDICAL_REVIEW');
    expect(res.body.escalation.reasons.join(' ')).toMatch(/allergy \(Amoxicillin\) matches the medicine Amoxil/);
  });

  it('URGENT for accidental extra doses: emergency instructions + SOS confirmation, no knowledge lookup', async () => {
    const { app, aiOrchestrator } = buildTestApp();
    const { elderToken } = await setup(app);
    await addMedicine(app, elderToken, { name: 'Amlong', ingredients: [{ name: 'Amlodipine' }] });
    const res = await report(app, elderToken, 'I accidentally took my BP tablet twice');
    expect(res.body.isEmergency).toBe(true);
    expect(res.body.escalation).toMatchObject({ category: 'URGENT_EMERGENCY', openSosConfirmation: true });
    expect(res.body.message).toMatch(/Call 112/);
    expect(aiOrchestrator.sideEffectLookups).toBe(0);
    expect(aiOrchestrator.interactionLookups).toBe(0);
  });

  it('the same symptom reported again within 7 days escalates to prompt review', async () => {
    const { app } = buildTestApp();
    const { elderToken } = await setup(app);
    expect((await report(app, elderToken, 'I have a headache')).body.escalation.category).toBe('NON_URGENT_FOLLOW_UP');
    const again = await report(app, elderToken, 'I have a headache again');
    expect(again.body.escalation.category).toBe('PROMPT_MEDICAL_REVIEW');
    expect(again.body.escalation.reasons.join(' ')).toMatch(/also reported 1 time in the last 7 days/);
  });

  it('replies in Hindi and Hinglish', async () => {
    const { app } = buildTestApp();
    const { elderToken } = await setup(app);
    const hi = await report(app, elderToken, 'मुझे चक्कर आ रहा है', 'hi');
    expect(hi.body.language).toBe('hi');
    expect(hi.body.message).toMatch(/चक्कर/);
    expect(hi.body.message).toMatch(/112/);
    const hinglish = await report(app, elderToken, 'mujhe chakkar aa raha hai', 'hinglish');
    expect(hinglish.body.message).toMatch(/Aaj hi doctor ya pharmacist|aaj hi apne doctor/i);
    expect(hinglish.body.escalation.label).toBe('Aaj hi doctor ya pharmacist se baat karein');
  });

  it('pure triage: unrecognised symptoms go UP to prompt review, never down', () => {
    const now = new Date('2026-12-06T12:00:00Z');
    const t = triageSideEffect({ emergency: detectEmergency('I just feel strange'), symptoms: [], medicines: [], allergies: [], previousReports: [], openDoseConcernTitles: [], now });
    expect(t.category).toBe('PROMPT_MEDICAL_REVIEW');
    expect(t.reasons[0]!.code).toBe('UNRECOGNISED_SYMPTOM');
    expect(allergyMatches([{ id: 'm', name: 'Crocin', genericName: null, brandName: null, doseUnit: null, unitsPerDose: null, ingredients: [{ name: 'Paracetamol', normalizedName: 'paracetamol', strengthAmount: null, strengthUnit: null }], prescription: null, schedules: [] }], [{ substance: 'Paracetamol', normalizedSubstance: 'paracetamol' }])).toHaveLength(1);
  });

  it('a question about doubling a dose is not an emergency; reports and questions are told apart', () => {
    expect(detectEmergency('Should I take a double dose if I missed one?').isEmergency).toBe(false);
    expect(isSideEffectStatement('What are the side effects of metformin?')).toBe(false);
    expect(isSideEffectStatement('I feel dizzy after my medicine')).toBe(true);
    expect(extractSymptoms('mujhe khujli ho rahi hai')).toEqual(['rash']);
  });
});

describe('caregiver brief and notifications', () => {
  it('stores a structured brief: symptoms, medicines with actual dose history, label interaction evidence, risk category, next steps', async () => {
    const { app, aiOrchestrator, notifications } = buildTestApp();
    const { elderId, elderToken, caregiverId, caregiverToken } = await setup(app);
    const a = await addMedicine(app, elderToken, { name: 'Clopilet', ingredients: [{ name: 'Clopidogrel' }] });
    const b = await addMedicine(app, elderToken, { name: 'Omez', ingredients: [{ name: 'Omeprazole' }] });
    aiOrchestrator.interactionMentionsToReturn = [
      {
        medicineId: a.body.medicine.id,
        otherMedicineId: b.body.medicine.id,
        matchedTerm: 'omeprazole',
        excerpt: 'Avoid concomitant use with omeprazole (fixture text).',
        sourceName: 'U.S. FDA drug label (openFDA)',
        edition: 'fixture',
        section: 'interactions',
        jurisdiction: 'United States',
        url: null,
        verificationStatus: 'unverified',
      },
    ];

    const res = await report(app, elderToken, 'I have bruising on my arms');
    expect(res.body.escalation.category).toBe('PROMPT_MEDICAL_REVIEW');
    // the elder's reply does not carry the caregiver brief
    expect(res.body.caregiverBrief).toBeUndefined();

    const concerns = await request(app).get(`/api/medication-safety/concerns?elderId=${elderId}`).set(auth(caregiverToken));
    const concern = concerns.body.concerns.find((c: { type: string }) => c.type === 'SIDE_EFFECT_REPORTED');
    expect(concern.title).toBe('Side effect reported: bruising or bleeding — contact the doctor or pharmacist today');
    const brief = concern.evidence.caregiverBrief;
    expect(brief).toMatchObject({ category: 'PROMPT_MEDICAL_REVIEW', symptoms: ['bruising or bleeding'], knowledgeLookup: 'USED' });
    expect(brief.medicines.map((m: { name: string }) => m.name).sort()).toEqual(['Clopilet', 'Omez']);
    expect(brief.medicines[0]).toHaveProperty('missed');
    expect(brief.interactionEvidence[0]).toMatchObject({ medicine: 'Clopilet', otherMedicine: 'Omez', verificationStatus: 'unverified', jurisdiction: 'United States' });
    expect(brief.nextSteps[0]).toMatch(/Help the elder contact their doctor or pharmacist today/);
    expect(brief.nextSteps.join(' ')).toMatch(/Do not stop, start or change any medicine/);
    expect(brief.wearables).toBeNull(); // not shared by the elder
    expect(concern.detail).toMatch(/possible interaction/);

    const pushed = [...notifications.notifications.values()].filter((n) => n.recipientId === caregiverId && n.title.startsWith('Side effect reported'));
    expect(pushed).toHaveLength(1);
  });

  it('includes wearable readings in the brief only when the elder shares them with caregivers', async () => {
    const { app, wearables } = buildTestApp();
    const { elderId, elderToken, caregiverToken } = await setup(app);
    await wearables.setSharing(elderId, true);
    await report(app, elderToken, 'I have a headache');
    const concerns = await request(app).get(`/api/medication-safety/concerns?elderId=${elderId}`).set(auth(caregiverToken));
    const brief = concerns.body.concerns.find((c: { type: string }) => c.type === 'SIDE_EFFECT_REPORTED').evidence.caregiverBrief;
    expect(brief.wearables).toMatchObject({ sharedWithCaregivers: true, available: false });
  });

  it('reminds linked caregivers once a day about serious concerns nobody acknowledged (no LLM)', async () => {
    const built = buildTestApp();
    const { app, deps } = built;
    const { elderId, elderToken, caregiverId } = await setup(app);
    await report(app, elderToken, 'I feel dizzy');

    let now = new Date(Date.now() + 13 * 3_600_000);
    const family = new FamilyService(deps.familyRepository, deps.auditLogger);
    const service = new MedicationSafetyService({
      repo: deps.medicationSafetyRepository,
      medicines: deps.medicinesRepository,
      doses: deps.doseRepository,
      caregivers: deps.familyRepository,
      family,
      notifications: new NotificationsService(deps.notificationsRepository),
      audit: deps.auditLogger,
      reference: deps.clinicalReference,
      now: () => now,
    });
    expect(await service.remindUnresolvedConcerns(elderId)).toBe(1);
    expect(await service.remindUnresolvedConcerns(elderId)).toBe(0); // deduplicated
    const reminders = [...built.notifications.notifications.values()].filter((n) => n.recipientId === caregiverId && n.title.startsWith('Reminder:'));
    expect(reminders).toHaveLength(1);
    expect(reminders[0]!.body).toMatch(/Not yet acknowledged: Side effect reported: dizziness/);
    now = new Date(now.getTime() + 21 * 3_600_000);
    expect(await service.remindUnresolvedConcerns(elderId)).toBe(1);
  });
});

describe('typed chat (/api/ai/ask) uses the same deterministic flow as voice', () => {
  it('a statement of feeling unwell is recorded and triaged, not sent to the LLM; a question still goes to the AI', async () => {
    const { app, aiOrchestrator, medicationSafety } = buildTestApp();
    const { elderToken } = await setup(app);
    const res = await request(app).post('/api/ai/ask').set(auth(elderToken)).send({ query: 'I feel dizzy after my BP tablet' });
    expect(res.status).toBe(200);
    expect(res.body.action).toBeNull();
    expect(res.body.escalation.category).toBe('PROMPT_MEDICAL_REVIEW');
    expect(res.body.sideEffectReportId).toBeTruthy();
    expect(medicationSafety.reports).toHaveLength(1);
    expect(aiOrchestrator.lastQuery).toBeNull();

    await request(app).post('/api/ai/ask').set(auth(elderToken)).send({ query: 'What are the side effects of metformin?' });
    expect(aiOrchestrator.lastQuery).toBe('What are the side effects of metformin?');
    expect(medicationSafety.reports).toHaveLength(1);
  });

  it('red flags typed into chat escalate with SOS confirmation and alert caregivers', async () => {
    const { app } = buildTestApp();
    const { elderToken } = await setup(app);
    const res = await request(app).post('/api/ai/ask').set(auth(elderToken)).send({ query: 'my lips are swollen and I cannot breathe' });
    expect(res.body.escalation).toMatchObject({ category: 'URGENT_EMERGENCY', openSosConfirmation: true });
    expect(res.body.response).toMatch(/Call 112/);
  });
});

describe('internal per-elder medication context for the AI service', () => {
  it('is only reachable with the internal key (never a user token)', async () => {
    const { app } = buildTestApp();
    const { elderId, elderToken } = await setup(app);
    expect((await request(app).get(`/internal/elders/${elderId}/medication-safety-context`)).status).toBe(401);
    expect((await request(app).get(`/internal/elders/${elderId}/medication-safety-context`).set(auth(elderToken))).status).toBe(401);
  });

  it('returns structured records for THAT elder only, lists missing data, and omits free-text descriptions', async () => {
    const { app } = buildTestApp();
    const { elderId, elderToken, otherElderId, otherElderToken } = await setup(app);
    const med = await addMedicine(app, elderToken, { name: 'Glycomet', genericName: 'Metformin', ingredients: [{ name: 'Metformin', strengthAmount: 500, strengthUnit: 'mg' }] });
    await request(app).put(`/api/medicines/${med.body.medicine.id}/prescription`).set(auth(elderToken)).send({ unitsPerDose: 1, timesPerDay: 2 });
    await request(app).post('/api/medication-safety/allergies').set(auth(elderToken)).send({ substance: 'Sulfa' });
    await report(app, elderToken, 'I feel sick after breakfast, my secret note');
    await addMedicine(app, otherElderToken, { name: 'Other elder medicine', ingredients: [{ name: 'Atenolol' }] });

    const res = await request(app).get(`/internal/elders/${elderId}/medication-safety-context`).set(INTERNAL);
    expect(res.status).toBe(200);
    expect(res.body.medicines).toHaveLength(1);
    expect(res.body.medicines[0]).toMatchObject({ name: 'Glycomet', genericName: 'Metformin', ingredients: [{ name: 'Metformin', strengthAmount: 500, strengthUnit: 'mg' }] });
    expect(res.body.medicines[0].doseHistory).toMatchObject({ windowDays: 7, taken: 0, skipped: 0, missed: 0 });
    expect(res.body.allergies).toEqual([{ substance: 'Sulfa' }]);
    expect(res.body.sideEffectReports[0]).toMatchObject({ symptoms: ['nausea'], isEmergency: false });
    expect(JSON.stringify(res.body)).not.toMatch(/secret note/);
    expect(res.body.missingInformation).toEqual(expect.arrayContaining(['date of birth (age)', 'kidney function', 'liver function']));
    expect(res.body.notRecordedBySathi).toEqual(['medical conditions / diagnoses', 'caregiver observations']);
    expect(res.body.safety.caveat).toMatch(/cannot confirm that a medicine is safe/);
    expect(JSON.stringify(res.body)).not.toMatch(/Other elder medicine|Atenolol/);

    const other = await request(app).get(`/internal/elders/${otherElderId}/medication-safety-context`).set(INTERNAL);
    expect(other.body.medicines.map((m: { name: string }) => m.name)).toEqual(['Other elder medicine']);
    expect(other.body.sideEffectReports).toEqual([]);
  });

  it('an elder can only ever ask the assistant about their own data', async () => {
    const { app, aiOrchestrator } = buildTestApp();
    const { elderId, otherElderId, otherElderToken } = await setup(app);
    // elderId in the body is ignored: the assistant always uses the token's own id
    await request(app).post('/api/ai/ask').set(auth(otherElderToken)).send({ query: 'What is metformin used for?', elderId });
    expect(aiOrchestrator.lastElderId).toBe(otherElderId);
  });
});
