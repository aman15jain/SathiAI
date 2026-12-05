import { ClinicalReference, type ClinicalReferenceFile } from '../../src/modules/medicationSafety/clinicalReference';

/**
 * TEST FIXTURE ONLY. The ingredient names ("testamol", "fixturin", ...) and every number below are
 * invented for exercising the engine's arithmetic and plumbing. They are NOT clinical data and
 * must never be copied into backend/data/clinical-reference.json.
 */
export const TEST_REFERENCE_FILE: ClinicalReferenceFile = {
  schemaVersion: 1,
  sources: [
    { id: 'test-source', name: 'Test Fixture Formulary', edition: '0th', licenseStatus: 'OPEN_LICENSE', licenseReference: 'test fixture' },
  ],
  ingredients: [
    {
      name: 'testamol',
      synonyms: ['testaminophen'],
      allergyGroups: ['test-class'],
      maxDailyDose: { amount: 1000, unit: 'mg', population: 'adults (test fixture)', citation: { sourceId: 'test-source', page: '12' } },
      renalCaution: { note: 'Fixture renal caution for testamol.', citation: { sourceId: 'test-source', page: '13' } },
      adverseEffects: [{ term: 'nausea', citation: { sourceId: 'test-source', page: '12' } }],
      verification: { status: 'VERIFIED', reviewedBy: 'Test Reviewer', reviewedOn: '2026-01-01' },
    },
    {
      name: 'fixturin',
      synonyms: [],
      allergyGroups: [],
      olderAdultCaution: { note: 'Fixture older-adult caution.', minAge: 65, citation: { sourceId: 'test-source', page: '20' } },
      adverseEffects: [],
      verification: { status: 'VERIFIED', reviewedBy: 'Test Reviewer', reviewedOn: '2026-01-01' },
    },
    {
      // Unverified: must be ignored by every rule.
      name: 'draftazole',
      synonyms: [],
      allergyGroups: [],
      maxDailyDose: { amount: 1, unit: 'mg', population: 'adults', citation: { sourceId: 'test-source', page: '99' } },
      adverseEffects: [],
      verification: { status: 'UNVERIFIED' },
    },
  ],
  interactions: [
    {
      ingredients: ['testamol', 'fixturin'],
      severity: 'MODERATE',
      description: 'Fixture interaction description.',
      citation: { sourceId: 'test-source', page: '30' },
      verification: { status: 'VERIFIED', reviewedBy: 'Test Reviewer', reviewedOn: '2026-01-01' },
    },
    {
      ingredients: ['testamol', 'draftazole'],
      severity: 'MAJOR',
      description: 'Unverified fixture interaction — must be ignored.',
      citation: { sourceId: 'test-source', page: '31' },
      verification: { status: 'UNVERIFIED' },
    },
  ],
};

export const testReference = () => new ClinicalReference(TEST_REFERENCE_FILE);
