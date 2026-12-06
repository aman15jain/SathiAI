import request from 'supertest';
import type { Express } from 'express';
import { describe, expect, it } from 'vitest';
import { buildTestApp } from './helpers/buildTestApp';

const elder = { email: 'elder@example.com', password: 'correct-horse-1', role: 'ELDER', fullName: 'Grandma Rose' };
const caregiver = { email: 'caregiver@example.com', password: 'correct-horse-2', role: 'CAREGIVER', fullName: 'Alex Sharma' };
const stranger = { email: 'stranger@example.com', password: 'correct-horse-3', role: 'CAREGIVER', fullName: 'Sam' };

async function setup(app: Express, opts: { link?: boolean; doseNow?: boolean } = {}) {
  const elderRes = await request(app).post('/api/auth/register').send(elder);
  const caregiverRes = await request(app).post('/api/auth/register').send(caregiver);
  const elderToken = elderRes.body.accessToken as string;
  const caregiverToken = caregiverRes.body.accessToken as string;
  let linkId: string | undefined;
  if (opts.link !== false) {
    const invite = await request(app).post('/api/family/links').set('Authorization', `Bearer ${caregiverToken}`).send({ email: elder.email });
    linkId = invite.body.link.id;
    await request(app).patch(`/api/family/links/${linkId}/accept`).set('Authorization', `Bearer ${elderToken}`).send();
  }
  if (opts.doseNow) {
    const medicine = await request(app).post('/api/medicines').set('Authorization', `Bearer ${elderToken}`).send({ name: 'Metformin', dosage: '500mg' });
    const nowIso = new Date().toISOString();
    await request(app)
      .post('/api/medicine-schedules')
      .set('Authorization', `Bearer ${elderToken}`)
      .send({ medicineId: medicine.body.medicine.id, timesOfDay: [nowIso.slice(11, 16)], startDate: nowIso.slice(0, 10) });
  }
  return { elderId: elderRes.body.user.id as string, caregiverId: caregiverRes.body.user.id as string, elderToken, caregiverToken, linkId };
}

function say(app: Express, token: string) {
  let sessionId: string | undefined;
  return async (transcript: string, language?: 'en' | 'hi') => {
    const res = await request(app)
      .post('/api/voice/command')
      .set('Authorization', `Bearer ${token}`)
      .send({ transcript, ...(language ? { language } : {}), ...(sessionId ? { sessionId } : {}) });
    expect(res.status).toBe(200);
    sessionId = res.body.sessionId;
    return res.body as {
      sessionId: string;
      category: string;
      type: string;
      response: string;
      language: string;
      style: string;
      action: Record<string, unknown> | null;
      expectsReply: boolean;
      awaiting: string | null;
      options: string[];
      refresh: string[];
    };
  };
}

describe('POST /api/voice/command — elder', () => {
  it('lists today’s medicines in Hinglish and reads the details only after "haan"', async () => {
    const { app } = buildTestApp();
    const { elderToken } = await setup(app, { doseNow: true });
    const talk = say(app, elderToken);

    const first = await talk('Sathi, meri aaj ki medicines kya hain?');
    expect(first).toMatchObject({ category: 'MEDICINE_QUERY', type: 'confirmation', expectsReply: true, awaiting: 'CONFIRMATION', style: 'hinglish' });
    expect(first.response).toMatch(/^Aaj aapki 1 medicine scheduled hai\. Kya main unki details bataun\?$/);

    const details = await talk('Haan');
    expect(details.type).toBe('information');
    expect(details.response).toContain('Metformin 500mg');
    expect(details.action).toBeNull();
  });

  it('marks a dose taken only after an explicit yes, through the normal dose rules', async () => {
    const { app, doses, audit } = buildTestApp();
    const { elderToken } = await setup(app, { doseNow: true });
    const talk = say(app, elderToken);

    const ask = await talk('I took my medicine');
    expect(ask).toMatchObject({ category: 'DOSE_ACTION', type: 'confirmation', awaiting: 'CONFIRMATION' });
    expect(ask.response).toMatch(/Should I mark Metformin 500mg, due at .*, as taken\?/);
    expect([...doses.doses.values()][0]?.status).toBe('SCHEDULED');

    const done = await talk('yes');
    expect(done.response).toBe('Done. Metformin 500mg is marked as taken.');
    expect(done.refresh).toEqual(['doses']);
    expect([...doses.doses.values()][0]?.status).toBe('TAKEN');
    expect(audit.entries.some((e) => e.action === 'DOSE_TAKEN')).toBe(true);
    expect(audit.entries.find((e) => e.action === 'VOICE_ACTION_CONFIRMED')?.metadata).toEqual({ kind: 'MARK_DOSE' });

    // Nothing left to confirm a second time.
    const again = await talk('I took my medicine');
    expect(again.response).toMatch(/no dose due/i);
  });

  it('never executes on an unclear or negative answer', async () => {
    const { app, doses } = buildTestApp();
    const { elderToken } = await setup(app, { doseNow: true });
    const talk = say(app, elderToken);

    await talk('Maine dawai le li');
    const unclear = await talk('maybe');
    expect(unclear).toMatchObject({ type: 'confirmation', awaiting: 'CONFIRMATION' });
    expect(unclear.response).toMatch(/haan ya nahi|yes or no/i);
    const giveUp = await talk('hmm I am not sure');
    expect(giveUp.type).toBe('information');
    expect([...doses.doses.values()][0]?.status).toBe('SCHEDULED');
    // The pending action is gone: a late "yes" does nothing.
    const lateYes = await talk('yes');
    expect(lateYes.category).not.toBe('DOSE_ACTION');
    expect([...doses.doses.values()][0]?.status).toBe('SCHEDULED');

    await talk('I took my medicine');
    const no = await talk('no');
    expect(no.response).toMatch(/cancelled/);
    expect([...doses.doses.values()][0]?.status).toBe('SCHEDULED');
  });

  it('a confirmation can never be answered from another account', async () => {
    const { app, doses } = buildTestApp();
    const { elderToken } = await setup(app, { doseNow: true });
    const otherElder = await request(app).post('/api/auth/register').send({ ...elder, email: 'other@example.com' });
    const talk = say(app, elderToken);
    const ask = await talk('I took my medicine');

    const res = await request(app)
      .post('/api/voice/command')
      .set('Authorization', `Bearer ${otherElder.body.accessToken}`)
      .send({ transcript: 'yes', sessionId: ask.sessionId });
    expect(res.status).toBe(200);
    expect(res.body.sessionId).not.toBe(ask.sessionId);
    expect([...doses.doses.values()][0]?.status).toBe('SCHEDULED');
  });

  it('opens the SOS confirmation screen but never triggers an SOS', async () => {
    const { app } = buildTestApp();
    const { elderToken } = await setup(app);
    const talk = say(app, elderToken);
    for (const t of ['I need help', 'Madad chahiye', 'मदद करो', 'Open emergency screen']) {
      const r = await talk(t);
      expect(r.action).toEqual({ type: 'TRIGGER_SOS' });
    }
    const chest = await talk('I have chest pain');
    expect(chest.action).toEqual({ type: 'TRIGGER_SOS' });
    expect(chest.response).toMatch(/112/);

    const events = await request(app).get('/api/emergency/events').set('Authorization', `Bearer ${elderToken}`);
    expect(events.body.events).toHaveLength(0);
  });

  it('refuses to change medicines and never lets the AI answer carry an action', async () => {
    const { app, aiOrchestrator } = buildTestApp();
    const { elderToken } = await setup(app);
    const talk = say(app, elderToken);
    const refuse = await talk('Increase my metformin dose');
    expect(refuse.response).toMatch(/can't start, stop or change/);
    expect(refuse.action).toBeNull();

    const answer = await talk('What is metformin used for?');
    expect(answer).toMatchObject({ type: 'information', action: null });
    expect(aiOrchestrator.lastGeneralQuery).toBe('What is metformin used for?');

    aiOrchestrator.failGeneralQuestion = true;
    const down = await talk('Metformin kis kaam aati hai?');
    expect(down).toMatchObject({ type: 'information', action: null });
    expect(down.response).toMatch(/jaankari nahi/);
  });

  it('asks which medicine, then answers from the knowledge base', async () => {
    const { app, aiOrchestrator } = buildTestApp();
    const { elderToken } = await setup(app);
    await request(app).post('/api/medicines').set('Authorization', `Bearer ${elderToken}`).send({ name: 'Metformin', dosage: '500mg' });
    await request(app).post('/api/medicines').set('Authorization', `Bearer ${elderToken}`).send({ name: 'Amlodipine', dosage: '5mg' });
    const talk = say(app, elderToken);

    const which = await talk('Mujhe meri medicine ke baare mein batao');
    expect(which).toMatchObject({ type: 'question', awaiting: 'CHOICE' });
    expect([...which.options].sort()).toEqual(['Amlodipine', 'Metformin']);
    const answer = await talk('Metformin');
    expect(answer.type).toBe('information');
    // The medicine RAG pipeline, never free conversation.
    expect(aiOrchestrator.lastQuery).toBe('What is Metformin used for?');
    expect(aiOrchestrator.lastGeneralQuery).toBeNull();

    await talk('What about its side effects?');
    expect(aiOrchestrator.lastQuery).toBe('What are the side effects of Metformin?');
  });

  it('navigates, goes back and starts games', async () => {
    const { app } = buildTestApp();
    const { elderToken } = await setup(app);
    const talk = say(app, elderToken);
    expect((await talk('Go to medicine safety')).action).toEqual({ type: 'NAVIGATE', screen: 'medicine_safety' });
    expect((await talk('Medicine safety screen kholo')).action).toEqual({ type: 'NAVIGATE', screen: 'medicine_safety' });
    expect((await talk('Open my profile')).action).toEqual({ type: 'NAVIGATE', screen: 'profile' });
    expect((await talk('Go back')).action).toEqual({ type: 'GO_BACK' });
    expect((await talk('Return to home')).action).toEqual({ type: 'NAVIGATE', screen: 'home' });
    expect((await talk('Start Pattern Recognition')).action).toEqual({ type: 'NAVIGATE', screen: 'game', params: { game: 'PATTERN_RECOGNITION' } });
    expect((await talk('Show notifications')).action).toEqual({ type: 'NAVIGATE', screen: 'communication' });
    expect((await talk('Open caregiver dashboard')).action).toBeNull();
    const rules = await talk('How do I play memory match?');
    expect(rules.response).toMatch(/matching pairs/);
  });

  it('repeats the last answer and stops', async () => {
    const { app } = buildTestApp();
    const { elderToken } = await setup(app);
    const talk = say(app, elderToken);
    const first = await talk('What can you do?');
    expect((await talk('repeat that')).response).toBe(first.response);
    expect((await talk('stop')).action).toEqual({ type: 'STOP_SPEAKING' });
  });

  it('switches the account language only after confirmation', async () => {
    const { app } = buildTestApp();
    const { elderToken } = await setup(app);
    const talk = say(app, elderToken);
    const ask = await talk('Hindi mein baat karo');
    expect(ask.type).toBe('confirmation');
    const done = await talk('haan');
    expect(done.action).toEqual({ type: 'PROFILE_UPDATED', preferredLanguage: 'hi' });
    const me = await request(app).get('/api/users/me').set('Authorization', `Bearer ${elderToken}`);
    expect(me.body.preferredLanguage ?? me.body.user?.preferredLanguage).toBe('hi');
  });

  it('phones an emergency contact after confirmation, and calls linked family in the app', async () => {
    const { app } = buildTestApp();
    const { elderToken, caregiverId } = await setup(app);
    await request(app).post('/api/emergency/contacts').set('Authorization', `Bearer ${elderToken}`).send({ name: 'Jane', phone: '+91 90000 11111', relationship: 'Daughter' });
    const talk = say(app, elderToken);

    const ask = await talk('Call my daughter');
    expect(ask).toMatchObject({ type: 'confirmation' });
    expect(ask.response).toBe('Should I phone Jane?');
    const call = await talk('yes');
    expect(call.action).toMatchObject({ type: 'CALL_CONTACT', contactName: 'Jane', phone: '+91 90000 11111' });

    const appCall = await talk('Video call my caregiver');
    expect(appCall.response).toMatch(/Alex Sharma isn't online in the app right now/);
    const start = await talk('yes');
    expect(start.action).toEqual({ type: 'START_CALL', userId: caregiverId, name: 'Alex Sharma', media: 'VIDEO' });

    const ec = await talk('Call my emergency contact');
    expect(ec.response).toBe('Should I phone Jane?');
  });

  it('sends a family message after confirmation (a message saying "I need help" is not an SOS)', async () => {
    const { app, communication } = buildTestApp();
    const { elderToken, caregiverId } = await setup(app);
    const talk = say(app, elderToken);
    const ask = await talk('Send a message to my caregiver saying I need help');
    expect(ask.type).toBe('confirmation');
    expect(ask.response).toContain('Should I send "I need help" to Alex Sharma?');
    expect(ask.response).toMatch(/say 'emergency'/);
    expect(communication.messages).toHaveLength(0);
    const sent = await talk('yes');
    expect(sent.response).toBe('Message sent to Alex Sharma.');
    expect(communication.messages[0]).toMatchObject({ recipientId: caregiverId, body: 'I need help' });

    // Missing text: the assistant asks for it.
    const noBody = await talk('Send a message to Alex');
    expect(noBody).toMatchObject({ awaiting: 'TEXT' });
    const confirm = await talk('I will be home by six');
    expect(confirm.response).toContain('"I will be home by six"');
  });

  it('accepts the newer fields only (strict body)', async () => {
    const { app } = buildTestApp();
    const { elderToken } = await setup(app);
    const res = await request(app).post('/api/voice/command').set('Authorization', `Bearer ${elderToken}`).send({ transcript: 'hi', action: 'TRIGGER_SOS' });
    expect(res.status).toBe(400);
  });
});

describe('POST /api/voice/command — caregiver', () => {
  it('summarises linked elders and reports missed doses and safety alerts', async () => {
    const { app } = buildTestApp();
    const { caregiverToken } = await setup(app, { doseNow: true });
    const talk = say(app, caregiverToken);
    const summary = await talk('Mere linked elders ki summary batao');
    expect(summary.category).toBe('CAREGIVER_QUERY');
    expect(summary.response).toMatch(/Grandma Rose: aaj 1 mein se 0 medicines li gayi/);
    expect((await talk('Kiski medicine miss hui?')).response).toBe('Aaj kisi ki dose miss nahi hui.');
    // With no verified clinical reference data the safety engine flags the medicine for review.
    expect((await talk('Show unresolved safety alerts')).response).toMatch(/^Grandma Rose has \d+ unresolved safety alerts?: .+\.$/);
    expect((await talk("What is today's adherence?")).response).toBe('Grandma Rose has taken 0 of 1 medicines today.');
  });

  it("opens an elder's dashboard by relationship, and cannot mark doses or open elder-only screens", async () => {
    const { app } = buildTestApp();
    const { caregiverToken, elderId } = await setup(app);
    const talk = say(app, caregiverToken);
    const open = await talk("Open mother's health dashboard");
    expect(open.action).toEqual({ type: 'NAVIGATE', screen: 'elder_health', params: { elderId } });
    expect((await talk('I took my medicine')).response).toBe('Only the elder can confirm their own doses.');
    expect((await talk('Open medicine safety')).action).toEqual({ type: 'NAVIGATE', screen: 'elder_safety', params: { elderId } });
    expect((await talk('Open emergency screen')).action).toEqual({ type: 'NAVIGATE', screen: 'alerts' });
  });

  it('a caregiver without an ACCEPTED link sees nothing, and a revoked link stops access at once', async () => {
    const { app } = buildTestApp();
    const { caregiverToken, elderToken, linkId } = await setup(app);
    const strangerRes = await request(app).post('/api/auth/register').send(stranger);
    const strangerTalk = say(app, strangerRes.body.accessToken);
    expect((await strangerTalk('Give me a summary')).response).toBe("You don't have any linked elders yet.");
    expect((await strangerTalk("Open mother's health dashboard")).action).toBeNull();

    const talk = say(app, caregiverToken);
    expect((await talk('Give me a summary')).response).toMatch(/Grandma Rose/);
    await request(app).delete(`/api/family/links/${linkId}`).set('Authorization', `Bearer ${elderToken}`).send();
    expect((await talk('Give me a summary')).response).toBe("You don't have any linked elders yet.");
  });
});
