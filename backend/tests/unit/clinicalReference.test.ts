import { resolve } from 'node:path';
import { describe, expect, it } from 'vitest';
import { ClinicalReference, clinicalReferenceFileSchema } from '../../src/modules/medicationSafety/clinicalReference';
import { convertAmount, containsWord, normalizeSubstance, sameQuantity } from '../../src/modules/medicationSafety/normalize';
import { TEST_REFERENCE_FILE, testReference } from '../fakes/testClinicalReference';

describe('ClinicalReference', () => {
  it('ships empty: the repository contains no clinical numbers until a clinician adds verified data', () => {
    const shipped = ClinicalReference.fromFile(resolve(__dirname, '../../data/clinical-reference.json'));
    expect(shipped.verifiedIngredientCount).toBe(0);
    expect(shipped.hasAnyInteractionData()).toBe(false);
  });

  it('uses only VERIFIED entries that name a reviewer', () => {
    const ref = testReference();
    expect(ref.ingredient('testamol')).not.toBeNull();
    expect(ref.ingredient('TestAminophen')?.name).toBe('testamol');
    expect(ref.ingredient('draftazole')).toBeNull();
    expect(ref.interaction('fixturin', 'testamol')?.severity).toBe('MODERATE');
    expect(ref.interaction('testamol', 'draftazole')).toBeNull();

    const noReviewer = new ClinicalReference({
      ...TEST_REFERENCE_FILE,
      ingredients: [{ ...TEST_REFERENCE_FILE.ingredients[0]!, verification: { status: 'VERIFIED', reviewedBy: '  ' } }],
      interactions: [],
    });
    expect(noReviewer.ingredient('testamol')).toBeNull();
  });

  it('rejects a source without a confirmed licence', () => {
    const parsed = clinicalReferenceFileSchema.safeParse({
      schemaVersion: 1,
      sources: [{ id: 'nfi', name: 'National Formulary of India', licenseStatus: 'PERMISSION_PENDING', licenseReference: 'n/a' }],
    });
    expect(parsed.success).toBe(false);
  });

  it('rejects a verified entry that cites an unknown source', () => {
    expect(
      () =>
        new ClinicalReference({
          ...TEST_REFERENCE_FILE,
          ingredients: [{ ...TEST_REFERENCE_FILE.ingredients[0]!, maxDailyDose: { amount: 1, unit: 'mg', population: 'x', citation: { sourceId: 'nope' } } }],
        }),
    ).toThrow(/unknown source "nope"/);
  });

  it('resolves citations to source name, edition and page', () => {
    expect(testReference().resolve({ sourceId: 'test-source', page: '12' })).toEqual({
      sourceId: 'test-source',
      sourceName: 'Test Fixture Formulary',
      edition: '0th',
      page: '12',
      section: undefined,
    });
  });
});

describe('normalize', () => {
  it('converts only mass units deterministically', () => {
    expect(convertAmount(0.5, 'g', 'mg')).toBe(500);
    expect(convertAmount(250, 'mcg', 'mg')).toBe(0.25);
    expect(convertAmount(5, 'ml', 'mg')).toBeNull();
    expect(convertAmount(10, 'IU', 'iu')).toBe(10);
    expect(sameQuantity({ amount: 1, unit: 'g' }, { amount: 1000, unit: 'mg' })).toBe(true);
    expect(sameQuantity({ amount: 5, unit: 'ml' }, { amount: 5, unit: 'mg' })).toBeNull();
  });

  it('normalizes names and matches whole words only', () => {
    expect(normalizeSubstance('  Paracetamol (IP) ')).toBe('paracetamol ip');
    expect(containsWord('Aspirin low dose', 'aspirin')).toBe(true);
    expect(containsWord('penicillin', 'pen')).toBe(false);
  });
});
