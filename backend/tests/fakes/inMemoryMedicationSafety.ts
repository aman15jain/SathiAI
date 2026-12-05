import { randomUUID } from 'node:crypto';
import type { ConcernStatus, Prisma } from '@prisma/client';
import type {
  AllergyRecord,
  ConcernRecord,
  CreateConcernInput,
  CreateSafetyCheckInput,
  CreateSideEffectReportInput,
  HealthProfileInput,
  HealthProfileRecord,
  MedicationSafetyRepository,
  SafetyCheckRecord,
  SideEffectReportRecord,
  UpdateConcernInput,
} from '../../src/modules/medicationSafety/medicationSafety.types';

const json = (v: Prisma.InputJsonValue) => JSON.parse(JSON.stringify(v)) as Prisma.JsonValue;

export class InMemoryMedicationSafetyRepository implements MedicationSafetyRepository {
  readonly profiles = new Map<string, HealthProfileRecord>();
  readonly allergies = new Map<string, AllergyRecord>();
  readonly concerns = new Map<string, ConcernRecord>();
  readonly checks: SafetyCheckRecord[] = [];
  readonly reports: SideEffectReportRecord[] = [];
  /** Set to simulate a database failure inside a safety check. */
  failNextCheck = false;
  private seq = 0;

  /** Strictly increasing timestamps keep "latest" ordering deterministic within one test. */
  private tick(): Date {
    this.seq += 1;
    return new Date(Date.now() + this.seq);
  }

  async getHealthProfile(elderId: string) {
    return this.profiles.get(elderId) ?? null;
  }

  async upsertHealthProfile(elderId: string, input: HealthProfileInput) {
    const now = new Date();
    const existing = this.profiles.get(elderId);
    const defined = Object.fromEntries(Object.entries(input).filter(([, v]) => v !== undefined));
    const profile: HealthProfileRecord = {
      id: existing?.id ?? randomUUID(),
      elderId,
      dateOfBirth: existing?.dateOfBirth ?? null,
      kidneyFunction: existing?.kidneyFunction ?? 'UNKNOWN',
      liverFunction: existing?.liverFunction ?? 'UNKNOWN',
      noKnownAllergies: existing?.noKnownAllergies ?? false,
      createdAt: existing?.createdAt ?? now,
      updatedAt: now,
      ...defined,
    };
    this.profiles.set(elderId, profile);
    return profile;
  }

  async listAllergies(elderId: string) {
    return [...this.allergies.values()].filter((a) => a.elderId === elderId);
  }

  async addAllergy(input: { elderId: string; substance: string; normalizedSubstance: string; reaction: string | null }) {
    const allergy: AllergyRecord = { id: randomUUID(), createdAt: new Date(), ...input };
    this.allergies.set(allergy.id, allergy);
    return allergy;
  }

  async findAllergy(id: string) {
    return this.allergies.get(id) ?? null;
  }

  async deleteAllergy(id: string) {
    this.allergies.delete(id);
  }

  async listConcerns(elderId: string, statuses?: ConcernStatus[]) {
    return [...this.concerns.values()].filter((c) => c.elderId === elderId && (!statuses || statuses.includes(c.status)));
  }

  async findConcernById(id: string) {
    return this.concerns.get(id) ?? null;
  }

  async findLatestConcernByFingerprint(elderId: string, fingerprint: string) {
    return (
      [...this.concerns.values()]
        .filter((c) => c.elderId === elderId && c.fingerprint === fingerprint)
        .sort((a, b) => b.createdAt.getTime() - a.createdAt.getTime())[0] ?? null
    );
  }

  async createConcern(input: CreateConcernInput) {
    const created = this.tick();
    const concern: ConcernRecord = {
      id: randomUUID(),
      elderId: input.elderId,
      medicineId: input.medicineId,
      type: input.type,
      severity: input.severity,
      status: 'OPEN',
      origin: input.origin,
      fingerprint: input.fingerprint,
      title: input.title,
      detail: input.detail,
      evidence: json(input.evidence),
      firstDetectedAt: input.detectedAt,
      lastDetectedAt: input.detectedAt,
      acknowledgedAt: null,
      acknowledgedBy: null,
      resolvedAt: null,
      resolvedBy: null,
      resolutionNote: null,
      createdAt: created,
      updatedAt: created,
    };
    this.concerns.set(concern.id, concern);
    return concern;
  }

  async updateConcern(id: string, input: UpdateConcernInput) {
    const concern = this.concerns.get(id);
    if (!concern) throw new Error('concern not found');
    const { evidence, ...rest } = input;
    Object.assign(concern, rest, evidence !== undefined ? { evidence: json(evidence) } : {}, { updatedAt: new Date() });
    return concern;
  }

  async createSafetyCheck(input: CreateSafetyCheckInput) {
    if (this.failNextCheck) {
      this.failNextCheck = false;
      throw new Error('simulated database failure');
    }
    const check: SafetyCheckRecord = { id: randomUUID(), createdAt: this.tick(), ...input, coverage: json(input.coverage) };
    this.checks.push(check);
    return check;
  }

  async listSafetyChecks(elderId: string, from: Date, to: Date) {
    return this.checks.filter((c) => c.elderId === elderId && c.createdAt >= from && c.createdAt <= to).reverse();
  }

  async findLatestSafetyCheck(elderId: string) {
    return [...this.checks].reverse().find((c) => c.elderId === elderId) ?? null;
  }

  async createSideEffectReport(input: CreateSideEffectReportInput) {
    const report: SideEffectReportRecord = { id: randomUUID(), createdAt: new Date(), ...input, associations: json(input.associations) };
    this.reports.push(report);
    return report;
  }

  async listSideEffectReports(elderId: string, from: Date, to: Date) {
    return this.reports.filter((r) => r.elderId === elderId && r.createdAt >= from && r.createdAt <= to).reverse();
  }

  async listElderIdsWithActiveMedicines() {
    return [];
  }
}
