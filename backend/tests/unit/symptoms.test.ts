import { describe, expect, it } from 'vitest';
import { ClinicalReference } from '../../src/modules/medicationSafety/clinicalReference';
import { associateSymptoms, detectEmergency, extractSymptoms } from '../../src/modules/medicationSafety/symptoms';
import { testReference } from '../fakes/testClinicalReference';

describe('detectEmergency', () => {
  it.each([
    'I think I took too many tablets',
    'I accidentally took a double dose',
    'my grandmother swallowed extra pills — overdose?',
    'I have chest pain after my medicine',
    "I can't breathe properly",
    'my lips and tongue are swollen',
    'she fainted after lunch',
    'he is having a fit',
    'I am vomiting blood',
    'सीने में दर्द हो रहा है',
    'मैं बेहोश महसूस कर रहा हूँ',
  ])('escalates: %s', (text) => {
    const result = detectEmergency(text);
    expect(result.isEmergency).toBe(true);
    expect(result.instructions).toContain('112');
  });

  it.each(['I feel a bit dizzy', 'I have a mild headache', 'feeling fit today', 'I took my medicine', 'some nausea after breakfast'])(
    'does not escalate: %s',
    (text) => {
      expect(detectEmergency(text).isEmergency).toBe(false);
    },
  );
});

describe('extractSymptoms', () => {
  it('maps free text (English and Hindi) onto the symptom vocabulary', () => {
    expect(extractSymptoms('I feel sick and dizzy, with loose motions')).toEqual(['nausea', 'diarrhoea', 'dizziness']);
    expect(extractSymptoms('मुझे चक्कर आ रहे हैं')).toEqual(['dizziness']);
    expect(extractSymptoms('nothing specific')).toEqual([]);
  });
});

describe('associateSymptoms', () => {
  const now = new Date('2026-06-15T06:00:00.000Z');
  const medicine = {
    id: 'm1',
    name: 'Testa 500',
    genericName: null,
    brandName: null,
    doseUnit: 'tablet',
    unitsPerDose: 1,
    ingredients: [{ name: 'testamol', normalizedName: 'testamol', strengthAmount: 500, strengthUnit: 'mg' }],
    prescription: null,
    schedules: [],
  };
  const takenTwoHoursAgo = { id: 'd1', medicineId: 'm1', status: 'TAKEN' as const, scheduledFor: new Date(now.getTime() - 2 * 3_600_000), respondedAt: new Date(now.getTime() - 2 * 3_600_000) };

  it('lists a documented adverse effect from VERIFIED data with its citation, plus timing — never causation', () => {
    const associations = associateSymptoms({ symptoms: ['nausea'], medicines: [medicine], doses: [takenTwoHoursAgo], reference: testReference(), now });
    expect(associations.map((a) => a.basis)).toEqual(['VERIFIED_DOCUMENTED_ADVERSE_EFFECT', 'RECENT_CONFIRMED_DOSE']);
    expect(associations[0]!.citations[0]).toMatchObject({ sourceName: 'Test Fixture Formulary', page: '12' });
    expect(associations[1]!.detail).toContain('Timing alone does not show the medicine caused it');
    for (const a of associations) expect(a.detail.toLowerCase()).not.toMatch(/\b(caused by|is causing|because of the medicine)\b/);
  });

  it('finds nothing documented without verified reference data', () => {
    const associations = associateSymptoms({ symptoms: ['nausea'], medicines: [medicine], doses: [], reference: ClinicalReference.empty(), now });
    expect(associations).toEqual([]);
  });
});
