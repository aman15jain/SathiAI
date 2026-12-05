import { describe, expect, it } from 'vitest';
import { generateDemoRecords } from '../../src/modules/wearables/demoData';
import { HEALTH_METRICS } from '../../src/modules/wearables/healthMetrics';
import { computeHealthSummary, type SummaryRecord } from '../../src/modules/wearables/healthSummary';
import { healthVoiceAnswer } from '../../src/modules/wearables/healthVoice';

const NOW = new Date('2026-12-03T09:30:00.000Z'); // 15:00 IST

const rec = (metricType: string, value: number, start: string, end = start, sourceName: string | null = 'Watch'): SummaryRecord => ({
  metricType,
  value,
  unit: HEALTH_METRICS[metricType as keyof typeof HEALTH_METRICS].unit,
  startTime: new Date(start),
  endTime: new Date(end),
  sourceName,
});

describe('demo data generator', () => {
  it('is deterministic, never in the future, labelled as demo, and uses catalog units', () => {
    const a = generateDemoRecords('elder-1', NOW, 30);
    const b = generateDemoRecords('elder-1', NOW, 30);
    expect(a).toEqual(b);
    expect(a.length).toBeGreaterThan(500);
    for (const r of a) {
      expect(r.endTime.getTime()).toBeLessThanOrEqual(NOW.getTime());
      expect(r.metadata.demo).toBe(true);
      expect(r.unit).toBe(HEALTH_METRICS[r.metricType].unit);
      expect(r.dedupeKey.startsWith('demo:')).toBe(true);
    }
    expect(new Set(a.map((r) => r.dedupeKey)).size).toBe(a.length);
  });

  it('differs per elder and deliberately leaves some metrics missing', () => {
    const a = generateDemoRecords('elder-1', NOW, 7);
    const b = generateDemoRecords('elder-2', NOW, 7);
    expect(a.map((r) => r.value)).not.toEqual(b.map((r) => r.value));
    const types = new Set(a.map((r) => r.metricType));
    for (const missing of ['BLOOD_GLUCOSE', 'BODY_TEMPERATURE', 'HYDRATION']) expect(types.has(missing as never)).toBe(false);
    for (const present of ['HEART_RATE', 'STEPS', 'SLEEP_SESSION', 'SLEEP_DEEP', 'BLOOD_OXYGEN', 'HEART_RATE_VARIABILITY']) expect(types.has(present as never)).toBe(true);
  });
});

describe('health summary', () => {
  it('reports missing data as null and lists it as missing — never as zero', () => {
    const s = computeHealthSummary([rec('HEART_RATE', 72, '2026-12-03T05:00:00Z')], NOW, 7);
    expect(s.today.steps).toBeNull();
    expect(s.today.walkingMinutes).toBeNull();
    expect(s.lastSleep).toBeNull();
    expect(s.missingMetrics).toContain('STEPS');
    expect(s.availableMetrics).toEqual(['HEART_RATE']);
    expect(s.daily.at(-1)!.steps).toBeNull();
  });

  it('keeps the measurement time of the latest reading', () => {
    const s = computeHealthSummary([rec('HEART_RATE', 70, '2026-12-03T04:00:00Z'), rec('HEART_RATE', 81, '2026-12-03T08:45:00Z')], NOW, 7);
    expect(s.latest.HEART_RATE).toMatchObject({ value: 81, measuredAt: '2026-12-03T08:45:00.000Z', source: 'Watch' });
    expect(s.heartRateToday).toMatchObject({ min: 70, max: 81, readings: 2 });
  });

  it('does not double-count daily totals reported by two sources', () => {
    const s = computeHealthSummary(
      [rec('STEPS', 4000, '2026-12-02T18:30:00Z', '2026-12-03T09:00:00Z', 'Phone'), rec('STEPS', 4600, '2026-12-02T18:30:00Z', '2026-12-03T09:00:00Z', 'Watch')],
      NOW,
      7,
    );
    expect(s.today.steps).toBe(4600);
  });

  it("attributes last night's sleep and its stages, and reports unreported stages as null", () => {
    const s = computeHealthSummary(
      [
        rec('SLEEP_SESSION', 420, '2026-12-02T17:00:00Z', '2026-12-03T00:00:00Z'),
        rec('SLEEP_DEEP', 60, '2026-12-02T18:00:00Z', '2026-12-02T19:00:00Z'),
        rec('SLEEP_DEEP', 30, '2026-12-02T21:00:00Z', '2026-12-02T21:30:00Z'),
        rec('SLEEP_REM', 80, '2026-12-02T22:00:00Z', '2026-12-02T23:20:00Z'),
      ],
      NOW,
      7,
    );
    expect(s.lastSleep).toMatchObject({ totalMinutes: 420, stages: { deep: 90, rem: 80, light: null, awake: null } });
    expect(s.daily.at(-1)!.sleepMinutes).toBe(420);
  });
});

describe('voice answers about wearable data', () => {
  it('repeats recorded values with their time and never judges a reading', () => {
    const s = computeHealthSummary(
      [rec('HEART_RATE', 104, '2026-12-03T08:00:00Z'), rec('STEPS', 3456, '2026-12-02T18:30:00Z', '2026-12-03T09:00:00Z')],
      NOW,
      7,
    );
    const hr = healthVoiceAnswer('what is my heart rate', s, NOW);
    expect(hr).toContain('104 bpm');
    expect(hr).toMatch(/contact your doctor/);
    // The disclaimer mentions "normal" on purpose; what must never appear is a judgement.
    expect(hr.toLowerCase()).not.toMatch(/\b(is|are|looks|seems) (normal|safe|healthy|fine|high|low|dangerous)\b/);
    expect(healthVoiceAnswer('how many steps did I walk today', s, NOW)).toContain('3,456 steps');
    expect(healthVoiceAnswer('how long did I sleep', s, NOW)).toMatch(/don't have last night's sleep/);
  });

  it('says when the data is demo data', () => {
    const s = { ...computeHealthSummary([], NOW, 7), demoMode: true };
    expect(healthVoiceAnswer('how many steps', s, NOW)).toMatch(/^This is demo data, not a real reading\./);
  });
  it('answers in Hindi with the same facts and the same doctor line', () => {
    const s = computeHealthSummary(
      [rec('HEART_RATE', 104, '2026-12-03T08:00:00Z'), rec('STEPS', 3456, '2026-12-02T18:30:00Z', '2026-12-03T09:00:00Z')],
      NOW,
      7,
    );
    const hr = healthVoiceAnswer('मेरी दिल की धड़कन कितनी है', s, NOW, 'hi');
    expect(hr).toContain('104 bpm');
    expect(hr).toContain('डॉक्टर से संपर्क करें');
    expect(healthVoiceAnswer('आज मैं कितने कदम चला', s, NOW, 'hi')).toContain('3,456 कदम');
    expect(healthVoiceAnswer('कल रात कितनी नींद आई', s, NOW, 'hi')).toContain('नींद का डेटा नहीं मिला');
    expect(healthVoiceAnswer('कितने कदम', { ...s, demoMode: true }, NOW, 'hi')).toMatch(/^यह डेमो डेटा है/);
  });
});
