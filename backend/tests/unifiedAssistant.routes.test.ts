import type { Express } from 'express';
import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { AppError } from '../src/common/errors/AppError';
import { parseUtterance, routeCommand } from '../src/modules/voice/assistant/commandRouter';
import type { SpeechClient } from '../src/modules/voice/speech.client';
import { buildTestApp } from './helpers/buildTestApp';

const elder = { email: 'elder@example.com', password: 'correct-horse-1', role: 'ELDER', fullName: 'Rose Sharma' };
const caregiver = { email: 'caregiver@example.com', password: 'correct-horse-2', role: 'CAREGIVER', fullName: 'Asha Sharma' };

async function accounts(app: Express) {
  const e = await request(app).post('/api/auth/register').send(elder);
  const c = await request(app).post('/api/auth/register').send(caregiver);
  const elderToken = e.body.accessToken as string;
  const caregiverToken = c.body.accessToken as string;
  const invite = await request(app).post('/api/family/links').set('Authorization', `Bearer ${caregiverToken}`).send({ email: elder.email });
  await request(app).patch(`/api/family/links/${invite.body.link.id}/accept`).set('Authorization', `Bearer ${elderToken}`).send();
  return { elderToken, caregiverToken, elderId: e.body.user.id as string };
}

function say(app: Express, token: string) {
  let sessionId: string | undefined;
  return async (transcript: string) => {
    const res = await request(app)
      .post('/api/voice/command')
      .set('Authorization', `Bearer ${token}`)
      .send({ transcript, ...(sessionId ? { sessionId } : {}) });
    expect(res.status).toBe(200);
    sessionId = res.body.sessionId;
    return res.body;
  };
}

const route = (text: string, role: 'ELDER' | 'CAREGIVER' = 'ELDER') => routeCommand(parseUtterance(text), role);

describe('command router: spoken Hindi, Hinglish and mixed script', () => {
  it.each([
    ['Meri medicines batao.', { category: 'MEDICINE_QUERY', name: 'LIST_TODAY' }],
    ['मेरी medicines बताओ', { category: 'MEDICINE_QUERY', name: 'LIST_TODAY' }],
    ['Aaj kitne steps chale?', { category: 'WEARABLE_QUERY', metric: 'STEPS', day: 'TODAY' }],
    ['आज कितने steps चले?', { category: 'WEARABLE_QUERY', metric: 'STEPS', day: 'TODAY' }],
    ['Medicine lene ke baad dizziness ho raha hai.', { category: 'SIDE_EFFECT_REPORT' }],
    ['Medicine लेने के बाद dizziness हो रहा है', { category: 'SIDE_EFFECT_REPORT' }],
    ['मैंने medicine ले ली', { category: 'DOSE_ACTION', name: 'TAKEN' }],
    ['My bookings', { category: 'BOOKING_QUERY', name: 'LIST' }],
    ['मेरी booking दिखाओ', { category: 'BOOKING_QUERY', name: 'LIST' }],
    ['Cancel my booking', { category: 'BOOKING_QUERY', name: 'CHANGE' }],
    ['I want to book a nurse', { category: 'BOOKING_QUERY', name: 'FIND' }],
    ['Mera BP kitna hai', { category: 'HEALTH_QUERY', name: 'VITAL', vital: 'BLOOD_PRESSURE' }],
    ['मेरी शुगर बताओ', { category: 'HEALTH_QUERY', name: 'VITAL', vital: 'BLOOD_GLUCOSE' }],
    ['Open health tracker', { category: 'NAVIGATION', screen: 'health_tracker' }],
  ])('%s', (text, expected) => {
    expect(route(text)).toMatchObject(expected);
  });

  it.each(['Mujhe caregiver ko call karna hai.', 'मुझे caregiver को call करना है', 'I want to call my caregiver'])('%s is a call', (text) => {
    expect(route(text)).toMatchObject({ category: 'CALL_CONTACT', name: 'CALL', media: 'AUDIO' });
  });

  it.each(['Meri mother ki health report dikhao.', 'मेरी mother की health report दिखाओ', "Show my mother's health"])("%s opens the linked elder for a caregiver, and never an elder's own data", (text) => {
    expect(route(text, 'CAREGIVER')).toMatchObject({ category: 'CAREGIVER_QUERY', name: 'OPEN_ELDER', screen: 'elder_health' });
    expect(route(text, 'ELDER')).toMatchObject({ category: 'CAREGIVER_QUERY' });
  });

  it.each([
    'which medicine is good for asthma',
    'asthma ki dawai batao',
    'medicine for high blood pressure',
    'fever medicine',
    'बुखार की दवा बताओ',
    'कब्ज की दवा बताओ',
    "I can't sleep at night",
    'मुझे नींद नहीं आती',
    'my medicine is finished',
    'I missed my tablet, what should I do?',
    'दवा छूट गई क्या करूँ',
  ])('sends the health question "%s" to the AI service', (text) => {
    expect(route(text)).toMatchObject({ category: 'GENERAL_QUESTION' });
  });

  it.each([
    ['my BP medicine today', { category: 'MEDICINE_QUERY', name: 'LIST_TODAY' }],
    ['meri sugar ki dawai batao', { category: 'MEDICINE_QUERY', name: 'LIST_TODAY' }],
    ['did I take my BP medicine', { category: 'MEDICINE_STATUS', name: 'TAKEN_TODAY' }],
    ['how did I sleep', { category: 'WEARABLE_QUERY', metric: 'SLEEP' }],
  ])('still answers "%s" from the person\'s own data', (text, expected) => {
    expect(route(text)).toMatchObject(expected);
  });

  it('treats a fall as an emergency, but not falling asleep', () => {
    expect(route('I fell down').category).toBe('EMERGENCY_SOS');
    expect(route('I fell asleep late').category).not.toBe('EMERGENCY_SOS');
  });

  it('leaves questions about a reading or a medicine to the AI service', () => {
    expect(route('My BP is high, what should I do?').category).toBe('GENERAL_QUESTION');
    expect(route('Why is my sugar high?').category).toBe('GENERAL_QUESTION');
  });
});

describe('assistant conversation', () => {
  it('keeps chat context, without app data, and never lets an answer carry an action', async () => {
    const { app, aiOrchestrator } = buildTestApp();
    const { elderToken } = await accounts(app);
    const talk = say(app, elderToken);
    aiOrchestrator.answerToReturn = { type: 'information', response: 'It is lovely in winter.', language: 'en', sources: ['sarvam'], action: null };

    const first = await talk('I was thinking about Delhi');
    expect(first).toMatchObject({ type: 'information', response: 'It is lovely in winter.', action: null });
    expect(aiOrchestrator.lastGeneralOptions).toEqual({ history: [], usePatientContext: true });

    await talk('Aaj kitne steps chale?');
    await talk('why do people go there');
    expect(aiOrchestrator.lastGeneralOptions?.history).toEqual([
      { role: 'user', text: 'I was thinking about Delhi' },
      { role: 'assistant', text: 'It is lovely in winter.' },
    ]);
  });

  it('reads aloud a cited answer without its source line, and does not remember it as chat', async () => {
    const { app, aiOrchestrator } = buildTestApp();
    const { elderToken } = await accounts(app);
    const talk = say(app, elderToken);
    aiOrchestrator.answerToReturn = {
      type: 'information',
      response: 'It helps control sugar. Source for Metformin: NFI.',
      spoken: 'It helps control sugar.',
      language: 'en',
      sources: ['knowledge_base:1'],
      action: null,
    };
    expect(await talk('What is metformin used for?')).toMatchObject({ response: expect.stringContaining('Source for'), speech: 'It helps control sugar.' });
    await talk('tell me something nice');
    expect(aiOrchestrator.lastGeneralOptions?.history).toEqual([]);
  });

  it("a caregiver's medicine question is reference-only", async () => {
    const { app, aiOrchestrator } = buildTestApp();
    const { caregiverToken } = await accounts(app);
    await say(app, caregiverToken)('What is metformin used for?');
    expect(aiOrchestrator.lastGeneralOptions?.usePatientContext).toBe(false);
  });

  it('adds care advice, never medicines, after recording a symptom, and remembers only that part', async () => {
    const { app, aiOrchestrator } = buildTestApp();
    const { elderToken } = await accounts(app);
    const talk = say(app, elderToken);
    aiOrchestrator.answerToReturn = {
      type: 'information',
      response: 'Please rest. Doctors commonly use Paracetamol.',
      chatText: 'Please rest.',
      language: 'en',
      sources: ['condition:headache', 'sarvam'],
      action: null,
    };
    const reply = await talk('I have a headache');
    expect(reply).toMatchObject({ category: 'SIDE_EFFECT_REPORT', action: null });
    expect(reply.response).toMatch(/Please rest\.$/);
    expect(reply.response).not.toContain('Paracetamol');
    await talk('since two days');
    expect(aiOrchestrator.lastGeneralOptions?.history).toEqual([
      { role: 'user', text: 'I have a headache' },
      { role: 'assistant', text: 'Please rest.' },
    ]);
  });

  it('falls back to a plain reply when the AI service is down, and commands keep working', async () => {
    const { app, aiOrchestrator } = buildTestApp();
    const { elderToken } = await accounts(app);
    const talk = say(app, elderToken);
    aiOrchestrator.failGeneralQuestion = true;
    expect((await talk('lovely weather')).response).toMatch(/didn't understand/);
    expect(await talk('Open health tracker')).toMatchObject({ action: { type: 'NAVIGATE', screen: 'health_tracker' } });
  });

  it('asks before calling the caregiver', async () => {
    const { app } = buildTestApp();
    const { elderToken } = await accounts(app);
    const ask = await say(app, elderToken)('Mujhe caregiver ko call karna hai.');
    expect(ask).toMatchObject({ category: 'CALL_CONTACT', type: 'confirmation', action: null });
    expect(ask.response).toContain('Asha');
  });

  it('reads the last recorded blood pressure without judging it', async () => {
    const { app } = buildTestApp();
    const { elderToken } = await accounts(app);
    const talk = say(app, elderToken);
    expect((await talk('What is my blood pressure')).response).toMatch(/no recent blood pressure/);
    const added = await request(app)
      .post('/api/health-tracker/logs')
      .set('Authorization', `Bearer ${elderToken}`)
      .send({ kind: 'BLOOD_PRESSURE', systolic: 128, diastolic: 82, measuredAt: new Date().toISOString() });
    expect(added.status).toBe(201);
    const reply = await talk('What is my blood pressure');
    expect(reply.response).toContain('128/82 mmHg');
    expect(reply.response).toMatch(/can’t judge/);
  });

  it('says when there are no bookings and opens the finder without booking anything', async () => {
    const { app } = buildTestApp();
    const { elderToken, caregiverToken } = await accounts(app);
    const talk = say(app, elderToken);
    expect((await talk('My bookings')).response).toMatch(/no upcoming caregiver visits/);
    expect((await say(app, caregiverToken)('My bookings')).response).toMatch(/no upcoming caregiver visits/);
    expect(await talk('Find a caregiver')).toMatchObject({ action: { type: 'NAVIGATE', screen: 'find_caregivers' } });
  });

  it("an elder asking for a relative's health is not shown their own", async () => {
    const { app } = buildTestApp();
    const { elderToken } = await accounts(app);
    expect(await say(app, elderToken)('Meri mother ki health report dikhao')).toMatchObject({ category: 'CAREGIVER_QUERY', action: null });
  });
});

describe('speech endpoints', () => {
  const speech: SpeechClient = {
    status: async () => ({ speechToText: true, textToSpeech: true }),
    transcribe: async (audio, contentType, language) => ({ transcript: `${audio.length} ${contentType} ${language}`, language }),
    speak: async (text) => ({ audio: Buffer.from(text), contentType: 'audio/mpeg' }),
  };

  it('reports speech as off when it is not configured', async () => {
    const { app } = buildTestApp();
    const { elderToken } = await accounts(app);
    const auth = { Authorization: `Bearer ${elderToken}` };
    expect((await request(app).get('/api/voice/speech-status').set(auth)).body).toMatchObject({ speechToText: false, textToSpeech: false });
    expect((await request(app).post('/api/voice/speak').set(auth).send({ text: 'hi' })).status).toBe(503);
  });

  it('transcribes and speaks for a signed-in user only', async () => {
    const { app } = buildTestApp({ speechClient: speech });
    const { elderToken } = await accounts(app);
    const auth = { Authorization: `Bearer ${elderToken}` };
    expect((await request(app).get('/api/voice/speech-status')).status).toBe(401);
    expect((await request(app).post('/api/voice/transcribe').set('Content-Type', 'audio/mp4').send(Buffer.from('abc'))).status).toBe(401);

    const heard = await request(app).post('/api/voice/transcribe?language=hi').set(auth).set('Content-Type', 'audio/webm;codecs=opus').send(Buffer.from('abc'));
    expect(heard.body).toEqual({ success: true, transcript: '3 audio/webm hi', language: 'hi' });
    const spoken = await request(app).post('/api/voice/speak').set(auth).send({ text: 'namaste', language: 'hi' });
    expect(spoken.headers['content-type']).toContain('audio/mpeg');
    expect(Buffer.from(spoken.body as Buffer).toString()).toBe('namaste');
  });

  it('rejects anything that is not a short audio clip', async () => {
    const { app } = buildTestApp({ speechClient: speech });
    const { elderToken } = await accounts(app);
    const post = (type: string, body: Buffer) => request(app).post('/api/voice/transcribe').set('Authorization', `Bearer ${elderToken}`).set('Content-Type', type).send(body);
    expect((await post('image/png', Buffer.from('abc'))).status).toBe(400);
    expect((await post('audio/mp4', Buffer.alloc(2 * 1024 * 1024 + 1))).status).toBe(413);
    expect((await request(app).post('/api/voice/speak').set('Authorization', `Bearer ${elderToken}`).send({ text: 'x'.repeat(2401) })).status).toBe(400);
  });

  it('answers 503 when the speech provider fails, so the app can fall back', async () => {
    const failing = { ...speech, speak: async () => Promise.reject(AppError.serviceUnavailable('down')) };
    const { app } = buildTestApp({ speechClient: failing });
    const { elderToken } = await accounts(app);
    expect((await request(app).post('/api/voice/speak').set('Authorization', `Bearer ${elderToken}`).send({ text: 'hi' })).status).toBe(503);
  });
});
