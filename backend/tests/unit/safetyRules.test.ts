import { describe, expect, it } from 'vitest';
import { ClinicalReference } from '../../src/modules/medicationSafety/clinicalReference';
import { computeDoseTracking } from '../../src/modules/medicationSafety/doseTracking';
import {
  evaluateMedicationSafety,
  type SafetyDose,
  type SafetyHealthProfile,
  type SafetyInput,
  type SafetyMedicine,
} from '../../src/modules/medicationSafety/safetyRules';
import { testReference } from '../fakes/testClinicalReference';

const NOW = new Date('2026-06-15T06:00:00.000Z'); // 11:30 IST

const fullProfile: SafetyHealthProfile = { dateOfBirth: new Date('1950-01-01'), kidneyFunction: 'NORMAL', liverFunction: 'NORMAL', noKnownAllergies: true };

function med(overrides: Partial<SafetyMedicine> & { id: string; name: string }): SafetyMedicine {
  return {
    genericName: null,
    brandName: null,
    doseUnit: 'tablet',
    unitsPerDose: 1,
    ingredients: [],
    prescription: null,
    schedules: [{ timesOfDay: ['02:30'], daysOfWeek: [], isActive: true }],
    ...overrides,
  };
}

const ing = (name: string, strengthAmount: number | null = 500, strengthUnit: string | null = 'mg') => ({
  name,
  normalizedName: name.toLowerCase(),
  strengthAmount,
  strengthUnit,
});

const rx = (overrides: Partial<NonNullable<SafetyMedicine['prescription']>> = {}) => ({
  prescribedName: null,
  prescribedStrengthAmount: null,
  prescribedStrengthUnit: null,
  unitsPerDose: 1,
  timesPerDay: 1,
  maxUnitsPerDay: null,
  ...overrides,
});

function input(overrides: Partial<SafetyInput>): SafetyInput {
  return { medicines: [], doses: [], healthProfile: fullProfile, allergies: [], reference: ClinicalReference.empty(), now: NOW, ...overrides };
}

const minutesAgo = (m: number) => new Date(NOW.getTime() - m * 60_000);
function dose(id: string, medicineId: string, status: SafetyDose['status'], respondedMinutesAgo: number | null, scheduledMinutesAgo = respondedMinutesAgo ?? 30): SafetyDose {
  return { id, medicineId, status, scheduledFor: minutesAgo(scheduledMinutesAgo), respondedAt: respondedMinutesAgo === null ? null : minutesAgo(respondedMinutesAgo) };
}

const types = (r: ReturnType<typeof evaluateMedicationSafety>) => r.concerns.map((c) => c.type);

describe('status semantics', () => {
  it('never reports a SAFE status — the best outcome is NO_ISSUES_DETECTED', () => {
    const result = evaluateMedicationSafety(input({}));
    expect(result.status).toBe('NO_ISSUES_DETECTED');
    expect(JSON.stringify(result).toLowerCase()).not.toMatch(/\bsafe\b(?! to)/);
  });

  it('is INCOMPLETE (not "no issues") when information is missing', () => {
    const result = evaluateMedicationSafety(input({ medicines: [med({ id: 'm1', name: 'Mystery tablet' })], healthProfile: null }));
    expect(result.status).toBe('INCOMPLETE');
    expect(types(result)).toContain('MISSING_CLINICAL_INFO');
    const health = result.concerns.find((c) => c.fingerprint === 'missing-info:health-profile')!;
    expect(health.detail).toContain('never assumed to be normal');
    expect(health.evidence.missing).toEqual(['date of birth', 'kidney function', 'liver function', 'allergies']);
  });

  it('reports every check whose data is missing as not performed or partial', () => {
    const result = evaluateMedicationSafety(input({ medicines: [med({ id: 'm1', name: 'A', ingredients: [ing('alpha')] }), med({ id: 'm2', name: 'B', ingredients: [ing('beta')] })] }));
    const interactions = result.coverage.find((c) => c.check === 'INTERACTIONS')!;
    expect(interactions.status).toBe('NOT_PERFORMED');
    expect(interactions.notes[0]).toMatch(/No verified interaction data/);
    const limits = result.coverage.find((c) => c.check === 'DAILY_DOSE_LIMIT')!;
    expect(limits.status).toBe('PARTIAL');
    expect(limits.notes.join(' ')).toMatch(/No verified daily limit is available for: alpha and beta/);
    expect(result.status).toBe('INCOMPLETE');
  });
});

describe('duplicate active ingredients', () => {
  it('flags two medicines containing the same ingredient', () => {
    const result = evaluateMedicationSafety(
      input({
        medicines: [
          med({ id: 'm1', name: 'Crocin', ingredients: [ing('Paracetamol')], prescription: rx() }),
          med({ id: 'm2', name: 'Dolo', ingredients: [ing('paracetamol', 650)], prescription: rx() }),
        ],
      }),
    );
    const dup = result.concerns.find((c) => c.type === 'DUPLICATE_INGREDIENT')!;
    expect(dup.severity).toBe('WARNING');
    expect(dup.title).toBe('Crocin and Dolo contain the same ingredient');
    expect(result.status).toBe('CONCERNS_FOUND');
  });

  it('only treats synonyms as the same substance when a VERIFIED reference says so', () => {
    const medicines = [
      med({ id: 'm1', name: 'A', ingredients: [ing('testamol')], prescription: rx() }),
      med({ id: 'm2', name: 'B', ingredients: [ing('testaminophen')], prescription: rx() }),
    ];
    expect(types(evaluateMedicationSafety(input({ medicines })))).not.toContain('DUPLICATE_INGREDIENT');
    expect(types(evaluateMedicationSafety(input({ medicines, reference: testReference() })))).toContain('DUPLICATE_INGREDIENT');
  });

  it('does not count a combination product against itself', () => {
    const result = evaluateMedicationSafety(input({ medicines: [med({ id: 'm1', name: 'Combo', ingredients: [ing('alpha'), ing('beta')], prescription: rx() })] }));
    expect(types(result)).not.toContain('DUPLICATE_INGREDIENT');
  });
});

describe('prescription comparison', () => {
  it('flags a strength that differs from the prescription', () => {
    const result = evaluateMedicationSafety(
      input({ medicines: [med({ id: 'm1', name: 'Glycomet', ingredients: [ing('metformin', 1000)], prescription: rx({ prescribedStrengthAmount: 500, prescribedStrengthUnit: 'mg' }) })] }),
    );
    const mismatch = result.concerns.find((c) => c.fingerprint === 'rx-strength:m1')!;
    expect(mismatch.severity).toBe('WARNING');
    expect(mismatch.detail).toContain('500 mg');
    expect(mismatch.detail).toContain('1000 mg');
  });

  it('treats 0.5 g and 500 mg as the same strength', () => {
    const result = evaluateMedicationSafety(
      input({ medicines: [med({ id: 'm1', name: 'X', ingredients: [ing('metformin', 0.5, 'g')], prescription: rx({ prescribedStrengthAmount: 500, prescribedStrengthUnit: 'mg' }) })] }),
    );
    expect(result.concerns.find((c) => c.fingerprint === 'rx-strength:m1')).toBeUndefined();
  });

  it('does not guess when units cannot be compared (mg vs ml)', () => {
    const result = evaluateMedicationSafety(
      input({ medicines: [med({ id: 'm1', name: 'Syrup', ingredients: [ing('alpha', 5, 'ml')], prescription: rx({ prescribedStrengthAmount: 250, prescribedStrengthUnit: 'mg' }) })] }),
    );
    expect(result.concerns.find((c) => c.fingerprint === 'rx-strength:m1')).toBeUndefined();
    expect(result.coverage.find((c) => c.check === 'PRESCRIPTION_MATCH')!.notes.join(' ')).toMatch(/can't be compared automatically/);
  });

  it('flags a different amount per dose', () => {
    const result = evaluateMedicationSafety(input({ medicines: [med({ id: 'm1', name: 'X', unitsPerDose: 2, ingredients: [ing('alpha')], prescription: rx({ unitsPerDose: 1 }) })] }));
    expect(result.concerns.find((c) => c.fingerprint === 'rx-units:m1')?.detail).toContain('1 tablet each time, but 2 tablets');
  });

  it('notes (INFO) when the prescribed name matches nothing recorded', () => {
    const result = evaluateMedicationSafety(input({ medicines: [med({ id: 'm1', name: 'Amlong', ingredients: [ing('amlodipine', 5)], prescription: rx({ prescribedName: 'Telmisartan' }) })] }));
    expect(result.concerns.find((c) => c.fingerprint === 'rx-name:m1')?.severity).toBe('INFO');
    const ok = evaluateMedicationSafety(input({ medicines: [med({ id: 'm1', name: 'Amlong', ingredients: [ing('amlodipine', 5)], prescription: rx({ prescribedName: 'Amlodipine 5mg' }) })] }));
    expect(ok.concerns.find((c) => c.fingerprint === 'rx-name:m1')).toBeUndefined();
  });
});

describe('dose frequency and daily maximum', () => {
  it('flags a schedule with more times a day than prescribed', () => {
    const m = med({ id: 'm1', name: 'X', ingredients: [ing('alpha')], prescription: rx({ timesPerDay: 2 }), schedules: [{ timesOfDay: ['02:30', '08:30', '14:30'], daysOfWeek: [], isActive: true }] });
    const result = evaluateMedicationSafety(input({ medicines: [m] }));
    const c = result.concerns.find((x) => x.type === 'DOSE_FREQUENCY_MISMATCH')!;
    expect(c.title).toMatch(/more often than prescribed/);
    expect(c.evidence).toMatchObject({ scheduledPerDay: 3, prescribedPerDay: 2 });
  });

  it('counts schedules per weekday instead of adding every schedule together', () => {
    const m = med({
      id: 'm1',
      name: 'X',
      ingredients: [ing('alpha')],
      prescription: rx({ timesPerDay: 1 }),
      schedules: [
        { timesOfDay: ['02:30'], daysOfWeek: [1, 3, 5], isActive: true },
        { timesOfDay: ['02:30'], daysOfWeek: [2, 4], isActive: true },
      ],
    });
    expect(types(evaluateMedicationSafety(input({ medicines: [m] })))).not.toContain('DOSE_FREQUENCY_MISMATCH');
  });

  it("is URGENT when the schedule exceeds the prescription's stated daily maximum", () => {
    const m = med({ id: 'm1', name: 'X', unitsPerDose: 2, ingredients: [ing('alpha')], prescription: rx({ unitsPerDose: 2, timesPerDay: 3, maxUnitsPerDay: 4 }), schedules: [{ timesOfDay: ['01:00', '07:00', '13:00'], daysOfWeek: [], isActive: true }] });
    const result = evaluateMedicationSafety(input({ medicines: [m] }));
    const c = result.concerns.find((x) => x.fingerprint === 'rx-max:planned:m1')!;
    expect(c.severity).toBe('URGENT');
    expect(result.status).toBe('URGENT');
  });
});

describe('verified daily limits (planned)', () => {
  it('flags a planned total above a VERIFIED limit, combining every medicine with the ingredient, and cites the source', () => {
    const medicines = [
      med({ id: 'm1', name: 'Testa 500', ingredients: [ing('testamol', 500)], prescription: rx(), schedules: [{ timesOfDay: ['01:00', '13:00'], daysOfWeek: [], isActive: true }] }),
      med({ id: 'm2', name: 'Testa cold', ingredients: [ing('testaminophen', 0.25, 'g')], prescription: rx() }),
    ];
    const result = evaluateMedicationSafety(input({ medicines, reference: testReference() }));
    const c = result.concerns.find((x) => x.fingerprint === 'limit:planned:testamol')!;
    expect(c.severity).toBe('URGENT');
    expect(c.evidence).toMatchObject({ plannedTotal: 1250, limit: 1000, unit: 'mg', citation: { sourceName: 'Test Fixture Formulary', page: '12' } });
  });

  it('ignores UNVERIFIED reference entries completely', () => {
    const medicines = [med({ id: 'm1', name: 'Draft', ingredients: [ing('draftazole', 500)], prescription: rx() })];
    const result = evaluateMedicationSafety(input({ medicines, reference: testReference() }));
    expect(types(result)).not.toContain('POSSIBLE_OVERDOSE');
    expect(result.coverage.find((c) => c.check === 'DAILY_DOSE_LIMIT')!.notes.join(' ')).toMatch(/No verified daily limit is available for: draftazole/);
  });

  it('never invents a limit: without verified data there is no overdose concern, only a coverage note', () => {
    const medicines = [med({ id: 'm1', name: 'Huge', unitsPerDose: 10, ingredients: [ing('paracetamol', 1000)], prescription: rx({ unitsPerDose: 10 }) })];
    const result = evaluateMedicationSafety(input({ medicines }));
    expect(types(result)).not.toContain('POSSIBLE_OVERDOSE');
    expect(result.status).not.toBe('NO_ISSUES_DETECTED');
  });
});

describe('confirmed doses (actual intake)', () => {
  const testa = med({ id: 'm1', name: 'Testa 500', ingredients: [ing('testamol', 500)], prescription: rx({ timesPerDay: 4 }), schedules: [{ timesOfDay: ['00:00', '04:00', '08:00', '12:00'], daysOfWeek: [], isActive: true }] });

  it('flags a possible overdose from cumulative CONFIRMED doses above a verified limit', () => {
    const doses = [dose('d1', 'm1', 'TAKEN', 600), dose('d2', 'm1', 'TAKEN', 360), dose('d3', 'm1', 'TAKEN', 120)];
    const result = evaluateMedicationSafety(input({ medicines: [testa], doses, reference: testReference() }));
    const c = result.concerns.find((x) => x.fingerprint === 'limit:confirmed:testamol')!;
    expect(c.severity).toBe('URGENT');
    expect(c.origin).toBe('EVENT');
    expect(c.detail).toContain('call 112');
    expect(c.evidence).toMatchObject({ confirmedTotal: 1500, confirmedDoseIds: ['d1', 'd2', 'd3'] });
  });

  it('does not assume a reminder means the medicine was swallowed', () => {
    const doses = [dose('d1', 'm1', 'TAKEN', 600), dose('d2', 'm1', 'REMINDED', null, 360), dose('d3', 'm1', 'REMINDED', null, 120)];
    const result = evaluateMedicationSafety(input({ medicines: [testa], doses, reference: testReference() }));
    // (The *planned* schedule exceeds the fixture limit on its own; only the confirmed-intake rule matters here.)
    expect(result.concerns.find((c) => c.fingerprint === 'limit:confirmed:testamol')).toBeUndefined();
    expect(result.coverage.find((c) => c.check === 'CONFIRMED_DOSES')!.notes[0]).toMatch(/reminder is never counted/);
    expect(computeDoseTracking([testa], doses, testReference(), NOW).medicines[0]!.confirmedLast24h).toBe(1);
  });

  it('flags two doses of the same ingredient confirmed close together (possible repeat)', () => {
    const other = med({ id: 'm2', name: 'Testa cold', ingredients: [ing('testamol', 100)], prescription: rx() });
    const doses = [dose('d1', 'm1', 'TAKEN', 50), dose('d2', 'm2', 'TAKEN', 20)];
    const result = evaluateMedicationSafety(input({ medicines: [testa, other], doses, reference: testReference() }));
    const c = result.concerns.find((x) => x.fingerprint === 'repeat:testamol')!;
    expect(c.type).toBe('EXCESS_CONFIRMED_DOSES');
    expect(c.evidence).toMatchObject({ minutesApart: 30 });
  });

  it('flags more confirmed doses in 24 hours than the prescription allows, and the prescription max', () => {
    const m = med({ id: 'm1', name: 'X', ingredients: [ing('alpha')], prescription: rx({ timesPerDay: 2, maxUnitsPerDay: 2 }) });
    const doses = [dose('d1', 'm1', 'TAKEN', 900), dose('d2', 'm1', 'TAKEN', 500), dose('d3', 'm1', 'TAKEN', 100)];
    const result = evaluateMedicationSafety(input({ medicines: [m], doses }));
    expect(result.concerns.find((x) => x.fingerprint === 'excess:m1')?.severity).toBe('WARNING');
    expect(result.concerns.find((x) => x.fingerprint === 'rx-max:confirmed:m1')?.severity).toBe('URGENT');
  });

  it('ignores confirmations older than 24 hours', () => {
    const doses = [dose('d1', 'm1', 'TAKEN', 26 * 60), dose('d2', 'm1', 'TAKEN', 25 * 60), dose('d3', 'm1', 'TAKEN', 60)];
    const result = evaluateMedicationSafety(input({ medicines: [testa], doses, reference: testReference() }));
    expect(result.concerns.find((c) => c.fingerprint === 'limit:confirmed:testamol')).toBeUndefined();
  });
});

describe('missed doses', () => {
  it('flags repeated missed doses and never advises doubling up', () => {
    const m = med({ id: 'm1', name: 'Amlong', ingredients: [ing('amlodipine', 5)], prescription: rx() });
    const doses = [dose('d1', 'm1', 'TAKEN', 3 * 24 * 60), dose('d2', 'm1', 'MISSED', null, 2 * 24 * 60), dose('d3', 'm1', 'MISSED', null, 24 * 60)];
    const result = evaluateMedicationSafety(input({ medicines: [m], doses }));
    const c = result.concerns.find((x) => x.type === 'REPEATED_MISSED_DOSES')!;
    expect(c.detail).toMatch(/2 in a row/);
    expect(c.detail).toContain("Don't take an extra or double dose");
    expect(c.eventKey).toBe('d3');
  });

  it('does not flag a single missed dose', () => {
    const m = med({ id: 'm1', name: 'Amlong', ingredients: [ing('amlodipine', 5)], prescription: rx() });
    const result = evaluateMedicationSafety(input({ medicines: [m], doses: [dose('d1', 'm1', 'MISSED', null, 60)] }));
    expect(types(result)).not.toContain('REPEATED_MISSED_DOSES');
  });
});

describe('allergies, interactions and health conditions', () => {
  it('flags a medicine containing a recorded allergy (URGENT)', () => {
    const m = med({ id: 'm1', name: 'Mox', ingredients: [ing('Amoxicillin', 250)], prescription: rx() });
    const result = evaluateMedicationSafety(input({ medicines: [m], allergies: [{ substance: 'amoxicillin', normalizedSubstance: 'amoxicillin' }] }));
    expect(result.concerns.find((c) => c.type === 'ALLERGY_MATCH')?.severity).toBe('URGENT');
  });

  it('matches an allergy group only through verified reference data', () => {
    const m = med({ id: 'm1', name: 'Testa', ingredients: [ing('testamol')], prescription: rx() });
    const allergies = [{ substance: 'test-class', normalizedSubstance: 'test class' }];
    expect(types(evaluateMedicationSafety(input({ medicines: [m], allergies })))).not.toContain('ALLERGY_MATCH');
    // normalizeSubstance("test-class") === "test class", and the fixture group is "test-class".
    const withRef = evaluateMedicationSafety(input({ medicines: [m], allergies, reference: testReference() }));
    expect(types(withRef)).toContain('ALLERGY_MATCH');
  });

  it('does not match an allergy on a partial word', () => {
    const m = med({ id: 'm1', name: 'Bactomox', ingredients: [ing('penicillin')], prescription: rx() });
    const result = evaluateMedicationSafety(input({ medicines: [m], allergies: [{ substance: 'pen', normalizedSubstance: 'pen' }] }));
    expect(types(result)).not.toContain('ALLERGY_MATCH');
  });

  it('matches an allergy against the medicine name when composition is not recorded', () => {
    const m = med({ id: 'm1', name: 'Aspirin 75', ingredients: [], prescription: rx() });
    const result = evaluateMedicationSafety(input({ medicines: [m], allergies: [{ substance: 'Aspirin', normalizedSubstance: 'aspirin' }] }));
    expect(result.concerns.find((c) => c.type === 'ALLERGY_MATCH')?.evidence).toMatchObject({ matched: 'Aspirin 75' });
    expect(result.coverage.find((c) => c.check === 'ALLERGIES')!.status).toBe('PARTIAL');
  });

  it('reports a verified interaction with its citation, and ignores unverified ones', () => {
    const medicines = [
      med({ id: 'm1', name: 'Testa', ingredients: [ing('testamol')], prescription: rx() }),
      med({ id: 'm2', name: 'Fixa', ingredients: [ing('fixturin')], prescription: rx() }),
      med({ id: 'm3', name: 'Draft', ingredients: [ing('draftazole')], prescription: rx() }),
    ];
    const result = evaluateMedicationSafety(input({ medicines, reference: testReference() }));
    const interactions = result.concerns.filter((c) => c.type === 'POSSIBLE_INTERACTION');
    expect(interactions).toHaveLength(1);
    expect(interactions[0]!.detail).toContain("Don't stop either medicine without medical advice");
    expect(interactions[0]!.evidence).toMatchObject({ citation: { page: '30' } });
    expect(result.coverage.find((c) => c.check === 'INTERACTIONS')!.notes[0]).toMatch(/not confirmed to be safe/);
  });

  it('raises a kidney caution only with verified guidance, and reports missing guidance otherwise', () => {
    const medicines = [med({ id: 'm1', name: 'Testa', ingredients: [ing('testamol')], prescription: rx() }), med({ id: 'm2', name: 'Other', ingredients: [ing('alpha')], prescription: rx() })];
    const healthProfile = { ...fullProfile, kidneyFunction: 'IMPAIRED' as const };
    const result = evaluateMedicationSafety(input({ medicines, healthProfile, reference: testReference() }));
    expect(result.concerns.filter((c) => c.type === 'HEALTH_CONDITION_CAUTION').map((c) => c.medicineId)).toEqual(['m1']);
    expect(result.coverage.find((c) => c.check === 'HEALTH_CONDITIONS')!.notes.join(' ')).toMatch(/No verified kidney\/liver guidance is available for: alpha/);
  });

  it('applies an older-adult caution from verified data using the recorded date of birth', () => {
    const medicines = [med({ id: 'm1', name: 'Fixa', ingredients: [ing('fixturin')], prescription: rx() })];
    const result = evaluateMedicationSafety(input({ medicines, reference: testReference() }));
    expect(result.concerns.find((c) => c.type === 'HEALTH_CONDITION_CAUTION')?.title).toMatch(/age \(76\)/);
  });
});

describe('language guardrails', () => {
  it('never tells anyone to double a dose or to stop a medicine on their own', () => {
    const medicines = [
      med({ id: 'm1', name: 'Testa', unitsPerDose: 3, ingredients: [ing('testamol')], prescription: rx({ unitsPerDose: 1, timesPerDay: 1, maxUnitsPerDay: 1 }), schedules: [{ timesOfDay: ['01:00', '05:00'], daysOfWeek: [], isActive: true }] }),
      med({ id: 'm2', name: 'Fixa', ingredients: [ing('fixturin'), ing('testamol')], prescription: rx() }),
    ];
    const doses = [dose('d1', 'm1', 'TAKEN', 30), dose('d2', 'm2', 'TAKEN', 10), dose('d3', 'm1', 'MISSED', null, 2000), dose('d4', 'm1', 'MISSED', null, 1500)];
    const result = evaluateMedicationSafety(input({ medicines, doses, reference: testReference(), allergies: [{ substance: 'fixturin', normalizedSubstance: 'fixturin' }] }));
    expect(result.concerns.length).toBeGreaterThan(5);
    for (const c of result.concerns) {
      expect(c.detail).not.toMatch(/\b(take|have) (a )?double\b/i);
      expect(c.detail).not.toMatch(/\bstop (taking|the medicine)\b/i);
      expect(c.detail.toLowerCase()).not.toMatch(/\bis safe\b/);
    }
  });
});
