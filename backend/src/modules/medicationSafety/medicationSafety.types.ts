import type {
  ConcernOrigin,
  ConcernSeverity,
  ConcernStatus,
  ElderAllergy,
  ElderHealthProfile,
  MedicationConcern,
  MedicationConcernType,
  MedicationSafetyCheck,
  OrganFunction,
  Prisma,
  ReportChannel,
  SafetyCheckStatus,
  SafetyCheckTrigger,
  SideEffectReport,
} from '@prisma/client';
import type { CheckCoverage } from './safetyRules';

export type ConcernRecord = MedicationConcern;
export type SafetyCheckRecord = MedicationSafetyCheck;
export type SideEffectReportRecord = SideEffectReport;
export type HealthProfileRecord = ElderHealthProfile;
export type AllergyRecord = ElderAllergy;
export type { SafetyCheckTrigger, ReportChannel, OrganFunction, ConcernStatus };

export interface CreateConcernInput {
  elderId: string;
  medicineId: string | null;
  type: MedicationConcernType;
  severity: ConcernSeverity;
  origin: ConcernOrigin;
  fingerprint: string;
  title: string;
  detail: string;
  evidence: Prisma.InputJsonValue;
  detectedAt: Date;
}

export interface UpdateConcernInput {
  severity?: ConcernSeverity;
  title?: string;
  detail?: string;
  evidence?: Prisma.InputJsonValue;
  lastDetectedAt?: Date;
  status?: ConcernStatus;
  acknowledgedAt?: Date | null;
  acknowledgedBy?: string | null;
  resolvedAt?: Date | null;
  resolvedBy?: string | null;
  resolutionNote?: string | null;
}

export interface CreateSafetyCheckInput {
  elderId: string;
  trigger: SafetyCheckTrigger;
  status: SafetyCheckStatus;
  concernCount: number;
  coverage: Prisma.InputJsonValue;
}

export interface CreateSideEffectReportInput {
  elderId: string;
  description: string;
  channel: ReportChannel;
  matchedSymptoms: string[];
  isEmergency: boolean;
  associations: Prisma.InputJsonValue;
}

export interface HealthProfileInput {
  dateOfBirth?: Date | null;
  kidneyFunction?: OrganFunction;
  liverFunction?: OrganFunction;
  noKnownAllergies?: boolean;
}

export interface MedicationSafetyRepository {
  getHealthProfile(elderId: string): Promise<HealthProfileRecord | null>;
  upsertHealthProfile(elderId: string, input: HealthProfileInput): Promise<HealthProfileRecord>;
  listAllergies(elderId: string): Promise<AllergyRecord[]>;
  addAllergy(input: { elderId: string; substance: string; normalizedSubstance: string; reaction: string | null }): Promise<AllergyRecord>;
  findAllergy(id: string): Promise<AllergyRecord | null>;
  deleteAllergy(id: string): Promise<void>;

  listConcerns(elderId: string, statuses?: ConcernStatus[]): Promise<ConcernRecord[]>;
  findConcernById(id: string): Promise<ConcernRecord | null>;
  /** Most recent concern (any status) with this fingerprint. */
  findLatestConcernByFingerprint(elderId: string, fingerprint: string): Promise<ConcernRecord | null>;
  createConcern(input: CreateConcernInput): Promise<ConcernRecord>;
  updateConcern(id: string, input: UpdateConcernInput): Promise<ConcernRecord>;

  createSafetyCheck(input: CreateSafetyCheckInput): Promise<SafetyCheckRecord>;
  listSafetyChecks(elderId: string, from: Date, to: Date): Promise<SafetyCheckRecord[]>;
  findLatestSafetyCheck(elderId: string): Promise<SafetyCheckRecord | null>;

  createSideEffectReport(input: CreateSideEffectReportInput): Promise<SideEffectReportRecord>;
  listSideEffectReports(elderId: string, from: Date, to: Date): Promise<SideEffectReportRecord[]>;

  /** Elders with at least one active medicine — the periodic review's work list. */
  listElderIdsWithActiveMedicines(): Promise<string[]>;
}

/** What a safety check returns to callers (medicines/adherence/voice) and the API. */
export interface SafetyCheckResult {
  checkId: string;
  status: SafetyCheckStatus;
  /** Every unresolved concern after this check (not only the ones this check found). */
  openConcerns: ConcernView[];
  newConcernIds: string[];
  coverage: CheckCoverage[];
  checkedAt: string;
}

export interface ConcernView {
  id: string;
  medicineId: string | null;
  type: MedicationConcernType;
  severity: ConcernSeverity;
  status: ConcernStatus;
  origin: ConcernOrigin;
  title: string;
  detail: string;
  evidence: unknown;
  firstDetectedAt: string;
  lastDetectedAt: string;
  acknowledgedAt: string | null;
  resolvedAt: string | null;
  resolutionNote: string | null;
}

/**
 * The hook other modules call when something medication-related happens. Implementations must
 * never throw: a monitoring failure is logged and the original action (saving a medicine,
 * confirming a dose) still succeeds — the periodic review catches up later.
 */
export interface MedicationMonitor {
  onEvent(elderId: string, trigger: SafetyCheckTrigger): Promise<SafetyCheckResult | null>;
}

/** Optional enrichment: documented side effects from the medicine knowledge base (RAG data,
 * served by the agentic-ai service). Always labelled with its verification status. */
export interface KnowledgeSideEffectMatch {
  medicineId: string;
  symptomId: string;
  excerpt: string;
  sourceName: string;
  edition: string | null;
  page: string | null;
  section: string | null;
  verificationStatus: 'verified' | 'unverified';
}

/** A pair of the elder's own medicines where one medicine's label text (interactions / warnings)
 * names the other. Evidence for a person to check — UNVERIFIED unless the source is verified; it
 * never feeds the deterministic interaction rule, which uses verified reference data only. */
export interface KnowledgeInteractionMention {
  medicineId: string;
  otherMedicineId: string;
  matchedTerm: string;
  excerpt: string;
  sourceName: string;
  edition: string | null;
  section: string | null;
  jurisdiction: string | null;
  url: string | null;
  verificationStatus: 'verified' | 'unverified';
}

export interface KnowledgeMedicineRef {
  id: string;
  name: string;
  genericName: string | null;
  brandName: string | null;
  ingredients: string[];
}

export interface SideEffectKnowledgeLookup {
  findDocumentedSideEffects(
    elderId: string,
    medicines: KnowledgeMedicineRef[],
    symptoms: { id: string; label: string; synonyms: string[] }[],
  ): Promise<KnowledgeSideEffectMatch[]>;
  /** Optional: label-documented interaction mentions between the given medicines. */
  findLabelInteractions?(elderId: string, medicines: KnowledgeMedicineRef[]): Promise<KnowledgeInteractionMention[]>;
}
