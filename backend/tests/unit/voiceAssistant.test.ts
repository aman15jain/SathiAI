import { describe, expect, it } from 'vitest';
import { ConversationStore } from '../../src/modules/voice/assistant/conversationStore';
import { VoiceAssistantService, type VoiceAssistantDeps } from '../../src/modules/voice/assistant/voiceAssistant.service';
import { dayKey } from '../../src/common/utils/dateRange';
import { RecordingAuditLogger } from '../fakes/recordingAuditLogger';
import { InMemoryVoiceRepository } from '../fakes/inMemoryVoice';

const ELDER = { userId: '00000000-0000-4000-8000-000000000001', role: 'ELDER' as const };

function summary(overrides: Record<string, unknown> = {}) {
  const now = new Date();
  const today = dayKey(now);
  const y = new Date(now.getTime() - 86_400_000);
  return {
    windowDays: 14,
    latest: { HEART_RATE: { value: 72, measuredAt: now.toISOString(), source: 'demo', device: null } },
    today: { date: today, steps: 3200, distanceMeters: null, walkingMinutes: null, exerciseMinutes: null, activeCalories: null, totalCalories: null, floorsClimbed: null },
    heartRateToday: { min: 60, max: 90, avg: 72, readings: 5, series: [] },
    lastSleep: { start: y.toISOString(), end: now.toISOString(), totalMinutes: 435, stages: {} },
    daily: [{ date: dayKey(y), steps: 4100, walkingMinutes: null, sleepMinutes: 400, avgHeartRate: null, restingHeartRate: null, bloodOxygen: null, activeCalories: null }],
    workouts: [],
    availableMetrics: [],
    missingMetrics: [],
    demoMode: false,
    demoLabel: null,
    connections: [],
    lastSyncAt: null,
    ...overrides,
  };
}

function build(opts: { health?: unknown; nowMs?: () => number } = {}) {
  const voiceRepo = new InMemoryVoiceRepository();
  const deps: VoiceAssistantDeps = {
    conversations: new ConversationStore(opts.nowMs),
    voiceRepo,
    doses: { listForElderInRange: async () => [] },
    medicines: { listMedicinesForElder: async () => [] },
    adherence: { markTaken: async () => { throw new Error('not expected'); }, markSkipped: async () => { throw new Error('not expected'); } },
    activity: { dailySummary: async () => [] },
    games: { listActiveGames: async () => [], listSessionsForElder: async () => [] },
    emergency: { listContactsForElder: async () => [], findActiveEventForElder: async () => null },
    family: { list: async () => [], assertCaregiverCanAccessElder: async () => undefined },
    users: { updateProfile: async () => { throw new Error('not expected'); } },
    communication: { contacts: async () => [], sendMessage: async () => { throw new Error('not expected'); }, canCommunicate: async () => false },
    audit: new RecordingAuditLogger(),
    missedAfterMinutes: 60,
    // The stub summaries are partial on purpose; only the fields the assistant reads are set.
    health: (opts.health ?? { summary: async () => summary() }) as unknown as VoiceAssistantDeps['health'],
  };
  const service = new VoiceAssistantService(deps);
  let sessionId: string | undefined;
  const talk = async (t: string, language?: string) => {
    const r = await service.process(ELDER, t, language, sessionId);
    sessionId = r.sessionId;
    return r;
  };
  return { service, talk, voiceRepo };
}

describe('VoiceAssistantService — wearables', () => {
  it('answers steps today and follows up "aur kal?" with yesterday’s steps', async () => {
    const { talk } = build();
    expect((await talk('Maine walk kiya tha aaj?')).response).toBe('Aapne aaj ab tak 3,200 steps complete kiye hain.');
    expect((await talk('Aur kal?')).response).toBe('Aapne kal 4,100 steps complete kiye the.');
    expect((await talk('and yesterday?')).response).toBe('You walked 4,100 steps yesterday.');
  });

  it('distinguishes missing data from a zero reading', async () => {
    const none = build({ health: { summary: async () => summary({ today: { ...summary().today, steps: null } }) } });
    expect((await none.talk('How many steps did I walk today?')).response).toBe("I don't have step data for today from your connected device.");
    const zero = build({ health: { summary: async () => summary({ today: { ...summary().today, steps: 0 } }) } });
    expect((await zero.talk('How many steps did I walk today?')).response).toBe('You walked 0 steps so far today.');
  });

  it('labels demo data and never judges a vital sign', async () => {
    const { talk } = build({ health: { summary: async () => summary({ demoMode: true }) } });
    const hr = await talk('Mera heart rate batao');
    expect(hr.response.startsWith('Yeh demo data hai, asli reading nahi.')).toBe(true);
    expect(hr.response).toMatch(/72 bpm/);
    expect(hr.response).toMatch(/doctor/);
    expect(hr.response).not.toMatch(/normal|healthy|safe/i);
  });

  it('answers in Hindi for Devanagari speech and opens the sleep screen when asked to show it', async () => {
    const { talk } = build();
    const r = await talk('मेरी नींद की रिपोर्ट दिखाओ');
    expect(r.language).toBe('hi');
    expect(r.response).toBe('कल रात आप लगभग 7 घंटे 15 मिनट सोए।');
    expect(r.action).toEqual({ type: 'NAVIGATE', screen: 'wearable_metric', params: { metric: 'SLEEP_SESSION' } });
  });

  it('reports a read failure instead of guessing', async () => {
    const { talk } = build({ health: { summary: async () => { throw new Error('db down'); } } });
    expect((await talk('What is my heart rate?')).response).toBe("I can't read your health data right now. Please try again later.");
  });
});

describe('VoiceAssistantService — conversation safety', () => {
  it('a pending confirmation expires after a minute and a late "yes" does nothing', async () => {
    let now = Date.now();
    const { talk } = build({ nowMs: () => now });
    const ask = await talk('Hindi mein baat karo');
    expect(ask.type).toBe('confirmation');
    now += 61_000;
    const late = await talk('yes');
    expect(late.type).toBe('information');
    expect(late.action).toBeNull();
  });

  it('a new session id starts a fresh conversation', async () => {
    const { service } = build();
    const first = await service.process(ELDER, 'Hindi mein baat karo', undefined, undefined);
    const other = await service.process(ELDER, 'yes', undefined, '11111111-1111-4111-8111-111111111111');
    expect(other.sessionId).not.toBe(first.sessionId);
    expect(other.action).toBeNull();
  });

  it('logs elder voice interactions with the routed intent', async () => {
    const { talk, voiceRepo } = build();
    await talk('Open Memory Match');
    const [logged] = await voiceRepo.listInteractionsForElder(ELDER.userId, new Date(0), new Date(Date.now() + 1000));
    expect(logged?.intentType).toBe('GAME_CONTROL');
  });
});
