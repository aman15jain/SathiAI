import type { ConcernSeverity, Prisma, SafetyCheckStatus } from '@prisma/client';
import type { FamilyAccessCheck } from '../../common/access/elderScope';
import type { AuditLogger } from '../../common/audit/auditLog';
import { AppError } from '../../common/errors/AppError';
import type { AuthContext } from '../../common/middleware/authenticate';
import { endOfDay } from '../../common/utils/dateRange';
import { logger } from '../../config/logger';
import type { MedicineRecord, MedicineScheduleRecord, MedicinesRepository } from '../medicines/medicines.types';
import type { NotificationsService } from '../notifications/notifications.service';
import type { DoseRepository } from '../reminders/reminders.types';
import type { ClinicalReference } from './clinicalReference';
import { computeDoseTracking, type DoseTracking } from './doseTracking';
import type {
  ConcernRecord,
  ConcernView,
  HealthProfileInput,
  MedicationMonitor,
  MedicationSafetyRepository,
  ReportChannel,
  SafetyCheckResult,
  SafetyCheckTrigger,
  SideEffectKnowledgeLookup,
} from './medicationSafety.types';
import { normalizeSubstance } from './normalize';
import { buildPrescriptionComparison, type PrescriptionComparison } from './prescriptionComparison';
import {
  deriveStatus,
  evaluateMedicationSafety,
  MONITORING_WINDOW_DAYS,
  type CheckCoverage,
  type ConcernCandidate,
  type SafetyDose,
  type SafetyInput,
  type SafetyMedicine,
} from './safetyRules';
import {
  ASSOCIATION_CAVEAT,
  associateSymptoms,
  detectEmergency,
  extractSymptoms,
  symptomLabel,
  symptomSynonyms,
  type SymptomAssociation,
} from './symptoms';

/** Shown with every safety status — the app can never confirm that a medicine is safe. */
export const SAFETY_CAVEAT =
  'Sathi only checks the information recorded in the app against the prescription and verified reference data. ' +
  "It cannot confirm that a medicine is safe. Always follow the doctor's or pharmacist's advice.";

export const STATUS_LABELS: Record<SafetyCheckStatus, string> = {
  URGENT: 'Needs attention now',
  CONCERNS_FOUND: 'Concerns found',
  INCOMPLETE: 'Check incomplete — some information is missing',
  NO_ISSUES_DETECTED: 'No issues found in the checks that could be done',
};

const AUTO_RESOLVED_NOTE = 'No longer detected by the latest automatic check.';
const SEVERITY_RANK: Record<ConcernSeverity, number> = { URGENT: 3, WARNING: 2, INFO: 1 };
const DAY_MS = 24 * 60 * 60 * 1000;

export interface MedicationSafetyDeps {
  repo: MedicationSafetyRepository;
  medicines: Pick<MedicinesRepository, 'listMedicinesForElder' | 'listSchedulesForElder' | 'findMedicineById'>;
  doses: Pick<DoseRepository, 'listForElderInRange'>;
  caregivers: { listAcceptedCaregiverIds(elderId: string): Promise<string[]> };
  family: FamilyAccessCheck;
  notifications: NotificationsService;
  audit: AuditLogger;
  reference: ClinicalReference;
  /** Optional RAG enrichment for side-effect reports; skipped for emergencies and on failure. */
  knowledge?: SideEffectKnowledgeLookup;
  now?: () => Date;
}

export interface SideEffectResult {
  reportId: string;
  isEmergency: boolean;
  emergency: { matched: string[]; instructions: string } | null;
  symptoms: string[];
  associations: SymptomAssociation[];
  knowledgeLookup: 'USED' | 'UNAVAILABLE' | 'SKIPPED';
  message: string;
  caveat: string;
}

export interface TimelineEntry {
  at: string;
  kind: 'DOSE_TAKEN' | 'DOSE_SKIPPED' | 'DOSE_MISSED' | 'SAFETY_CHECK' | 'SIDE_EFFECT_REPORTED' | 'EMERGENCY_REPORTED' | 'CONCERN_RAISED' | 'CONCERN_RESOLVED';
  title: string;
  detail: string | null;
  severity: ConcernSeverity | null;
  refId: string;
}

function toView(c: ConcernRecord): ConcernView {
  return {
    id: c.id,
    medicineId: c.medicineId,
    type: c.type,
    severity: c.severity,
    status: c.status,
    origin: c.origin,
    title: c.title,
    detail: c.detail,
    evidence: c.evidence,
    firstDetectedAt: c.firstDetectedAt.toISOString(),
    lastDetectedAt: c.lastDetectedAt.toISOString(),
    acknowledgedAt: c.acknowledgedAt?.toISOString() ?? null,
    resolvedAt: c.resolvedAt?.toISOString() ?? null,
    resolutionNote: c.resolutionNote,
  };
}

function bySeverityThenRecent(a: ConcernRecord, b: ConcernRecord): number {
  return SEVERITY_RANK[b.severity] - SEVERITY_RANK[a.severity] || b.lastDetectedAt.getTime() - a.lastDetectedAt.getTime();
}

function eventKeyOf(c: ConcernRecord): string | undefined {
  const evidence = c.evidence as { eventKey?: unknown } | null;
  return typeof evidence?.eventKey === 'string' ? evidence.eventKey : undefined;
}

/** True when the concern is about this medicine, directly or as one of several medicines. */
export function concernMentionsMedicine(c: ConcernRecord | ConcernView, medicineId: string): boolean {
  return c.medicineId === medicineId || JSON.stringify(c.evidence ?? null).includes(medicineId);
}

export function toSafetyMedicine(m: MedicineRecord, schedules: MedicineScheduleRecord[]): SafetyMedicine {
  return {
    id: m.id,
    name: m.name,
    genericName: m.genericName,
    brandName: m.brandName,
    doseUnit: m.doseUnit,
    unitsPerDose: m.unitsPerDose,
    ingredients: m.ingredients.map((i) => ({
      name: i.name,
      normalizedName: i.normalizedName,
      strengthAmount: i.strengthAmount,
      strengthUnit: i.strengthUnit,
    })),
    prescription: m.prescription
      ? {
          prescribedName: m.prescription.prescribedName,
          prescribedStrengthAmount: m.prescription.prescribedStrengthAmount,
          prescribedStrengthUnit: m.prescription.prescribedStrengthUnit,
          unitsPerDose: m.prescription.unitsPerDose,
          timesPerDay: m.prescription.timesPerDay,
          maxUnitsPerDay: m.prescription.maxUnitsPerDay,
        }
      : null,
    schedules: schedules.filter((s) => s.medicineId === m.id).map((s) => ({ timesOfDay: s.timesOfDay, daysOfWeek: s.daysOfWeek, isActive: s.isActive })),
  };
}

/**
 * Deterministic medication safety monitoring. Runs `evaluateMedicationSafety` (pure rules) over
 * the elder's recorded data, keeps one concern row per issue across repeated checks, notifies
 * linked caregivers about new WARNING/URGENT concerns, and records every run for the timeline.
 * No LLM is involved in any decision here.
 */
export class MedicationSafetyService implements MedicationMonitor {
  private readonly now: () => Date;

  constructor(private readonly deps: MedicationSafetyDeps) {
    this.now = deps.now ?? (() => new Date());
  }

  // ---- monitoring --------------------------------------------------------------------------

  /** MedicationMonitor: never throws, so a monitoring failure can't undo the user's action. */
  async onEvent(elderId: string, trigger: SafetyCheckTrigger): Promise<SafetyCheckResult | null> {
    try {
      return await this.runCheck(elderId, trigger);
    } catch (err) {
      logger.error({ err, elderId, trigger }, 'medication safety check failed');
      return null;
    }
  }

  async runCheck(elderId: string, trigger: SafetyCheckTrigger): Promise<SafetyCheckResult> {
    const now = this.now();
    const { input } = await this.loadInput(elderId, now);
    const evaluation = evaluateMedicationSafety(input);
    const { open, alert } = await this.reconcile(elderId, evaluation.concerns, now);
    const status = deriveStatus(open.map((c) => c.severity), evaluation.coverage);
    const check = await this.deps.repo.createSafetyCheck({
      elderId,
      trigger,
      status,
      concernCount: open.length,
      coverage: evaluation.coverage as unknown as Prisma.InputJsonValue,
    });
    await this.notifyCaregivers(elderId, alert);
    return {
      checkId: check.id,
      status,
      openConcerns: open.map(toView),
      newConcernIds: alert.map((c) => c.id),
      coverage: evaluation.coverage,
      checkedAt: now.toISOString(),
    };
  }

  /** Periodic review over every elder with an active medicine. One failure doesn't stop the rest. */
  async runPeriodicReview(): Promise<number> {
    const elderIds = await this.deps.repo.listElderIdsWithActiveMedicines();
    let reviewed = 0;
    for (const elderId of elderIds) {
      if (await this.onEvent(elderId, 'PERIODIC_REVIEW')) reviewed++;
    }
    return reviewed;
  }

  private async loadInput(elderId: string, now: Date): Promise<{ input: SafetyInput; medicines: MedicineRecord[]; schedules: MedicineScheduleRecord[] }> {
    const from = new Date(now.getTime() - (MONITORING_WINDOW_DAYS + 1) * DAY_MS);
    const [medicines, schedules, doses, profile, allergies] = await Promise.all([
      this.deps.medicines.listMedicinesForElder(elderId, true),
      this.deps.medicines.listSchedulesForElder(elderId),
      this.deps.doses.listForElderInRange(elderId, from, endOfDay(now)),
      this.deps.repo.getHealthProfile(elderId),
      this.deps.repo.listAllergies(elderId),
    ]);
    const active = medicines.filter((m) => m.isActive);
    const activeIds = new Set(active.map((m) => m.id));
    const input: SafetyInput = {
      medicines: active.map((m) => toSafetyMedicine(m, schedules)),
      doses: doses
        .filter((d) => activeIds.has(d.medicineId))
        .map<SafetyDose>((d) => ({ id: d.id, medicineId: d.medicineId, scheduledFor: d.scheduledFor, status: d.status, respondedAt: d.respondedAt })),
      healthProfile: profile
        ? { dateOfBirth: profile.dateOfBirth, kidneyFunction: profile.kidneyFunction, liverFunction: profile.liverFunction, noKnownAllergies: profile.noKnownAllergies }
        : null,
      allergies: allergies.map((a) => ({ substance: a.substance, normalizedSubstance: a.normalizedSubstance })),
      reference: this.deps.reference,
      now,
    };
    return { input, medicines, schedules };
  }

  /**
   * Keeps exactly one unresolved row per fingerprint:
   *  - already open -> refreshed (and re-opened + re-alerted if it's a new event of that kind);
   *  - a person already resolved these exact facts -> left resolved (not re-raised);
   *  - otherwise -> created.
   * CONFIGURATION concerns that are no longer detected are auto-resolved; EVENT concerns always
   * wait for a person.
   */
  private async reconcile(elderId: string, candidates: ConcernCandidate[], now: Date): Promise<{ open: ConcernRecord[]; alert: ConcernRecord[] }> {
    const { repo } = this.deps;
    const active = await repo.listConcerns(elderId, ['OPEN', 'ACKNOWLEDGED']);
    const byFingerprint = new Map(active.map((c) => [c.fingerprint, c]));
    const alert: ConcernRecord[] = [];
    const seen = new Set<string>();

    for (const candidate of candidates) {
      if (seen.has(candidate.fingerprint)) continue;
      seen.add(candidate.fingerprint);
      const evidence = { ...candidate.evidence, eventKey: candidate.eventKey } as Prisma.InputJsonValue;
      const existing = byFingerprint.get(candidate.fingerprint);

      if (existing) {
        const newEvent = candidate.origin === 'EVENT' && eventKeyOf(existing) !== candidate.eventKey;
        const updated = await repo.updateConcern(existing.id, {
          severity: candidate.severity,
          title: candidate.title,
          detail: candidate.detail,
          evidence,
          lastDetectedAt: now,
          ...(newEvent && existing.status === 'ACKNOWLEDGED' ? { status: 'OPEN', acknowledgedAt: null, acknowledgedBy: null } : {}),
        });
        byFingerprint.set(candidate.fingerprint, updated);
        if (newEvent) alert.push(updated);
        continue;
      }

      const latest = await repo.findLatestConcernByFingerprint(elderId, candidate.fingerprint);
      if (latest && latest.status === 'RESOLVED' && latest.resolvedBy && eventKeyOf(latest) === candidate.eventKey) continue;

      const created = await repo.createConcern({
        elderId,
        medicineId: candidate.medicineId,
        type: candidate.type,
        severity: candidate.severity,
        origin: candidate.origin,
        fingerprint: candidate.fingerprint,
        title: candidate.title,
        detail: candidate.detail,
        evidence,
        detectedAt: now,
      });
      byFingerprint.set(candidate.fingerprint, created);
      alert.push(created);
    }

    for (const concern of active) {
      if (concern.origin !== 'CONFIGURATION' || seen.has(concern.fingerprint)) continue;
      await repo.updateConcern(concern.id, { status: 'RESOLVED', resolvedAt: now, resolvedBy: null, resolutionNote: AUTO_RESOLVED_NOTE });
      byFingerprint.delete(concern.fingerprint);
    }

    const open = [...byFingerprint.values()].filter((c) => c.status !== 'RESOLVED').sort(bySeverityThenRecent);
    return { open, alert };
  }

  private async notifyCaregivers(elderId: string, concerns: ConcernRecord[]): Promise<void> {
    const notable = concerns.filter((c) => c.severity !== 'INFO');
    if (notable.length === 0) return;
    const caregiverIds = await this.deps.caregivers.listAcceptedCaregiverIds(elderId);
    for (const concern of notable) {
      for (const recipientId of caregiverIds) {
        await this.deps.notifications.notify({
          recipientId,
          type: 'MEDICATION_SAFETY',
          title: concern.severity === 'URGENT' ? `Urgent: ${concern.title}` : concern.title,
          body: concern.detail,
          data: { elderId, concernId: concern.id, severity: concern.severity, concernType: concern.type },
        });
      }
    }
  }

  // ---- reads -------------------------------------------------------------------------------

  async summary(elderId: string): Promise<{
    status: SafetyCheckStatus;
    statusLabel: string;
    caveat: string;
    openConcerns: ConcernView[];
    coverage: CheckCoverage[];
    tracking: DoseTracking;
    lastCheckedAt: string | null;
    reference: { verifiedIngredientCount: number; interactionDataLoaded: boolean };
  }> {
    const now = this.now();
    const { input } = await this.loadInput(elderId, now);
    // Read-only: a fresh evaluation supplies coverage, and its findings also feed the status so
    // the summary is never more optimistic than the data, even before the next stored check.
    const evaluation = evaluateMedicationSafety(input);
    const [open, lastCheck] = await Promise.all([
      this.deps.repo.listConcerns(elderId, ['OPEN', 'ACKNOWLEDGED']),
      this.deps.repo.findLatestSafetyCheck(elderId),
    ]);
    const status = deriveStatus([...open.map((c) => c.severity), ...evaluation.concerns.map((c) => c.severity)], evaluation.coverage);
    return {
      status,
      statusLabel: STATUS_LABELS[status],
      caveat: SAFETY_CAVEAT,
      openConcerns: [...open].sort(bySeverityThenRecent).map(toView),
      coverage: evaluation.coverage,
      tracking: computeDoseTracking(input.medicines, input.doses, this.deps.reference, now),
      lastCheckedAt: lastCheck?.createdAt.toISOString() ?? null,
      reference: {
        verifiedIngredientCount: this.deps.reference.verifiedIngredientCount,
        interactionDataLoaded: this.deps.reference.hasAnyInteractionData(),
      },
    };
  }

  async listConcerns(elderId: string, includeResolved: boolean): Promise<ConcernView[]> {
    const concerns = await this.deps.repo.listConcerns(elderId, includeResolved ? undefined : ['OPEN', 'ACKNOWLEDGED']);
    return [...concerns].sort(bySeverityThenRecent).map(toView);
  }

  /** Everything the medicine details screen needs that is deterministic (no AI). */
  async medicineOverview(elderId: string, medicineId: string): Promise<{
    medicine: MedicineRecord;
    schedules: MedicineScheduleRecord[];
    comparison: PrescriptionComparison;
    concerns: ConcernView[];
    status: SafetyCheckStatus;
    statusLabel: string;
    caveat: string;
    tracking: DoseTracking['medicines'][number] | null;
  }> {
    const medicine = await this.deps.medicines.findMedicineById(medicineId);
    if (!medicine || medicine.elderId !== elderId) throw AppError.notFound('Medicine not found');

    const now = this.now();
    const { input, schedules } = await this.loadInput(elderId, now);
    const mine = schedules.filter((s) => s.medicineId === medicineId);
    const safetyMedicine = toSafetyMedicine(medicine, mine);
    const evaluation = evaluateMedicationSafety(input);
    const stored = (await this.deps.repo.listConcerns(elderId, ['OPEN', 'ACKNOWLEDGED'])).filter((c) => concernMentionsMedicine(c, medicineId));
    const fresh = evaluation.concerns.filter((c) => c.medicineId === medicineId || JSON.stringify(c.evidence).includes(medicineId));
    // Coverage gaps that affect this medicine: global ones (e.g. no interaction data at all) and
    // any note naming the medicine or one of its ingredients.
    const mentions = [medicine.name, ...medicine.ingredients.map((i) => i.name)];
    const relevantCoverage = evaluation.coverage.filter(
      (c) => c.status === 'NOT_PERFORMED' || (c.status === 'PARTIAL' && c.notes.some((n) => mentions.some((m) => n.includes(m)))),
    );
    const status = medicine.isActive
      ? deriveStatus([...stored.map((c) => c.severity), ...fresh.map((c) => c.severity)], relevantCoverage)
      : 'INCOMPLETE';
    const tracking = computeDoseTracking(input.medicines, input.doses, this.deps.reference, now).medicines.find((t) => t.medicineId === medicineId) ?? null;

    return {
      medicine,
      schedules: mine,
      comparison: buildPrescriptionComparison(safetyMedicine, {
        prescriberName: medicine.prescription?.prescriberName,
        prescribedOn: medicine.prescription?.prescribedOn,
      }),
      concerns: stored.sort(bySeverityThenRecent).map(toView),
      status,
      statusLabel: STATUS_LABELS[status],
      caveat: SAFETY_CAVEAT,
      tracking,
    };
  }

  async timeline(elderId: string, from: Date, to: Date): Promise<TimelineEntry[]> {
    const [checks, reports, concerns, doses, medicines] = await Promise.all([
      this.deps.repo.listSafetyChecks(elderId, from, to),
      this.deps.repo.listSideEffectReports(elderId, from, to),
      this.deps.repo.listConcerns(elderId),
      this.deps.doses.listForElderInRange(elderId, from, to),
      this.deps.medicines.listMedicinesForElder(elderId, true),
    ]);
    const names = new Map(medicines.map((m) => [m.id, m.name]));
    const inRange = (d: Date | null): d is Date => !!d && d.getTime() >= from.getTime() && d.getTime() <= to.getTime();
    const entries: TimelineEntry[] = [];

    for (const d of doses) {
      const name = names.get(d.medicineId) ?? 'Medicine';
      if (d.status === 'TAKEN' && d.respondedAt) {
        entries.push({ at: d.respondedAt.toISOString(), kind: 'DOSE_TAKEN', title: `${name}: confirmed taken`, detail: null, severity: null, refId: d.id });
      } else if (d.status === 'SKIPPED' && d.respondedAt) {
        entries.push({ at: d.respondedAt.toISOString(), kind: 'DOSE_SKIPPED', title: `${name}: skipped`, detail: null, severity: null, refId: d.id });
      } else if (d.status === 'MISSED') {
        entries.push({ at: (d.missedAt ?? d.scheduledFor).toISOString(), kind: 'DOSE_MISSED', title: `${name}: missed`, detail: null, severity: null, refId: d.id });
      }
    }
    for (const c of checks) {
      entries.push({
        at: c.createdAt.toISOString(),
        kind: 'SAFETY_CHECK',
        title: `Safety check — ${STATUS_LABELS[c.status]}`,
        detail: `${c.concernCount} unresolved concern${c.concernCount === 1 ? '' : 's'} (${c.trigger.toLowerCase().replace(/_/g, ' ')})`,
        severity: null,
        refId: c.id,
      });
    }
    for (const r of reports) {
      entries.push({
        at: r.createdAt.toISOString(),
        kind: r.isEmergency ? 'EMERGENCY_REPORTED' : 'SIDE_EFFECT_REPORTED',
        title: r.isEmergency ? 'Emergency symptoms reported' : 'Side effect reported',
        detail: r.description,
        severity: r.isEmergency ? 'URGENT' : 'WARNING',
        refId: r.id,
      });
    }
    for (const c of concerns) {
      if (inRange(c.firstDetectedAt)) entries.push({ at: c.firstDetectedAt.toISOString(), kind: 'CONCERN_RAISED', title: c.title, detail: c.detail, severity: c.severity, refId: c.id });
      if (inRange(c.resolvedAt)) {
        entries.push({ at: c.resolvedAt.toISOString(), kind: 'CONCERN_RESOLVED', title: `Resolved: ${c.title}`, detail: c.resolutionNote, severity: null, refId: c.id });
      }
    }
    return entries.sort((a, b) => b.at.localeCompare(a.at)).slice(0, 300);
  }

  // ---- concern actions -----------------------------------------------------------------------

  private async accessibleConcern(actor: AuthContext, concernId: string): Promise<ConcernRecord> {
    const concern = await this.deps.repo.findConcernById(concernId);
    if (!concern) throw AppError.notFound('Concern not found');
    if (actor.role === 'ELDER') {
      if (concern.elderId !== actor.userId) throw AppError.notFound('Concern not found');
      return concern;
    }
    if (actor.role === 'CAREGIVER') {
      try {
        await this.deps.family.assertCaregiverCanAccessElder(actor.userId, concern.elderId);
      } catch {
        // Same response as "doesn't exist", so ids can't be probed.
        throw AppError.notFound('Concern not found');
      }
      return concern;
    }
    throw AppError.notFound('Concern not found');
  }

  async acknowledge(actor: AuthContext, concernId: string): Promise<ConcernView> {
    const concern = await this.accessibleConcern(actor, concernId);
    if (concern.status === 'RESOLVED') throw AppError.conflict('This concern is already resolved');
    if (concern.status === 'ACKNOWLEDGED') return toView(concern);
    const updated = await this.deps.repo.updateConcern(concernId, { status: 'ACKNOWLEDGED', acknowledgedAt: this.now(), acknowledgedBy: actor.userId });
    await this.deps.audit.log({ actorId: actor.userId, action: 'MEDICATION_CONCERN_ACKNOWLEDGED', targetType: 'MedicationConcern', targetId: concernId });
    return toView(updated);
  }

  async resolve(actor: AuthContext, concernId: string, note: string | undefined): Promise<ConcernView> {
    const concern = await this.accessibleConcern(actor, concernId);
    if (concern.status === 'RESOLVED') throw AppError.conflict('This concern is already resolved');
    const updated = await this.deps.repo.updateConcern(concernId, {
      status: 'RESOLVED',
      resolvedAt: this.now(),
      resolvedBy: actor.userId,
      resolutionNote: note?.trim() || null,
    });
    await this.deps.audit.log({ actorId: actor.userId, action: 'MEDICATION_CONCERN_RESOLVED', targetType: 'MedicationConcern', targetId: concernId });
    return toView(updated);
  }

  // ---- side-effect reports -----------------------------------------------------------------

  /**
   * The emergency check runs first and synchronously. An emergency never waits on the AI
   * service: the knowledge-base lookup is skipped entirely, and the response carries escalation
   * instructions. Associations are "possible" only and never claim causation.
   */
  async reportSideEffect(elderId: string, description: string, channel: ReportChannel): Promise<SideEffectResult> {
    const emergency = detectEmergency(description);
    const symptoms = extractSymptoms(description);
    const now = this.now();

    const { input } = await this.loadInput(elderId, now);
    const associations = associateSymptoms({ symptoms, medicines: input.medicines, doses: input.doses, reference: this.deps.reference, now });

    let knowledgeLookup: SideEffectResult['knowledgeLookup'] = 'SKIPPED';
    if (!emergency.isEmergency && this.deps.knowledge && symptoms.length && input.medicines.length) {
      try {
        const matches = await this.deps.knowledge.findDocumentedSideEffects(
          elderId,
          input.medicines.map((m) => ({ id: m.id, name: m.name, genericName: m.genericName, brandName: m.brandName, ingredients: m.ingredients.map((i) => i.name) })),
          symptoms.map((id) => ({ id, label: symptomLabel(id), synonyms: symptomSynonyms(id) })),
        );
        const names = new Map(input.medicines.map((m) => [m.id, m.name]));
        for (const match of matches) {
          const name = names.get(match.medicineId);
          if (!name) continue;
          const verified = match.verificationStatus === 'verified';
          associations.push({
            medicineId: match.medicineId,
            medicineName: name,
            symptom: symptomLabel(match.symptomId),
            basis: 'KNOWLEDGE_BASE_SIDE_EFFECT',
            detail: `${symptomLabel(match.symptomId)} is mentioned among the side effects listed for ${name}${verified ? '' : ' (from a summary that has not been clinically verified)'}: "${match.excerpt}"`,
            verification: verified ? 'VERIFIED' : 'UNVERIFIED',
            citations: [{ sourceId: '', sourceName: match.sourceName, edition: match.edition ?? undefined, page: match.page ?? undefined, section: match.section ?? undefined }],
          });
        }
        knowledgeLookup = 'USED';
      } catch (err) {
        logger.warn({ err: err instanceof Error ? err.name : 'unknown' }, 'side-effect knowledge lookup unavailable');
        knowledgeLookup = 'UNAVAILABLE';
      }
    }

    const report = await this.deps.repo.createSideEffectReport({
      elderId,
      description,
      channel,
      matchedSymptoms: symptoms,
      isEmergency: emergency.isEmergency,
      associations: associations as unknown as Prisma.InputJsonValue,
    });

    const symptomText = symptoms.length ? symptoms.map(symptomLabel).join(', ') : 'a symptom';
    const concern = await this.deps.repo.createConcern({
      elderId,
      medicineId: null,
      type: emergency.isEmergency ? 'EMERGENCY_SYMPTOMS_REPORTED' : 'SIDE_EFFECT_REPORTED',
      severity: emergency.isEmergency ? 'URGENT' : 'WARNING',
      origin: 'EVENT',
      fingerprint: `side-effect:${report.id}`,
      title: emergency.isEmergency ? `Emergency symptoms reported: ${emergency.matched.map((m) => m.label).join(', ')}` : `Side effect reported: ${symptomText}`,
      detail: `Reported (${channel.toLowerCase()}): "${description}". ${emergency.isEmergency ? 'Emergency instructions were shown.' : ASSOCIATION_CAVEAT}`,
      evidence: {
        rule: 'SIDE_EFFECT_REPORT',
        eventKey: report.id,
        reportId: report.id,
        symptoms,
        redFlags: emergency.matched.map((m) => m.id),
        possibleAssociations: associations.map((a) => ({ medicineId: a.medicineId, medicineName: a.medicineName, basis: a.basis })),
      } as Prisma.InputJsonValue,
      detectedAt: now,
    });
    await this.notifyCaregivers(elderId, [concern]);
    await this.deps.audit.log({ actorId: elderId, action: 'SIDE_EFFECT_REPORTED', targetType: 'SideEffectReport', targetId: report.id, metadata: { emergency: emergency.isEmergency } });
    await this.onEvent(elderId, 'SIDE_EFFECT_REPORTED');

    return {
      reportId: report.id,
      isEmergency: emergency.isEmergency,
      emergency: emergency.isEmergency ? { matched: emergency.matched.map((m) => m.label), instructions: emergency.instructions! } : null,
      symptoms: symptoms.map(symptomLabel),
      associations,
      knowledgeLookup,
      message: emergency.isEmergency
        ? emergency.instructions!
        : "Thank you for telling me. I've recorded this and let your family know. Don't stop or change any medicine on your own — please tell your doctor or pharmacist. If you start to feel much worse, call 112.",
      caveat: ASSOCIATION_CAVEAT,
    };
  }

  listSideEffectReports(elderId: string, from: Date, to: Date) {
    return this.deps.repo.listSideEffectReports(elderId, from, to);
  }

  // ---- health profile & allergies ----------------------------------------------------------

  async getHealthProfile(elderId: string) {
    const [profile, allergies] = await Promise.all([this.deps.repo.getHealthProfile(elderId), this.deps.repo.listAllergies(elderId)]);
    return {
      profile: {
        dateOfBirth: profile?.dateOfBirth ? profile.dateOfBirth.toISOString().slice(0, 10) : null,
        kidneyFunction: profile?.kidneyFunction ?? 'UNKNOWN',
        liverFunction: profile?.liverFunction ?? 'UNKNOWN',
        noKnownAllergies: profile?.noKnownAllergies ?? false,
      },
      allergies: allergies.map((a) => ({ id: a.id, substance: a.substance, reaction: a.reaction, createdAt: a.createdAt.toISOString() })),
    };
  }

  async updateHealthProfile(elderId: string, input: HealthProfileInput) {
    const allergies = await this.deps.repo.listAllergies(elderId);
    if (input.noKnownAllergies && allergies.length) throw AppError.conflict('Remove the recorded allergies before choosing "no known allergies"');
    await this.deps.repo.upsertHealthProfile(elderId, input);
    await this.deps.audit.log({ actorId: elderId, action: 'HEALTH_PROFILE_UPDATED', targetType: 'ElderHealthProfile', targetId: elderId });
    const safety = await this.onEvent(elderId, 'HEALTH_PROFILE_CHANGED');
    return { ...(await this.getHealthProfile(elderId)), safety };
  }

  async addAllergy(elderId: string, substance: string, reaction: string | undefined) {
    const allergy = await this.deps.repo.addAllergy({ elderId, substance: substance.trim(), normalizedSubstance: normalizeSubstance(substance), reaction: reaction?.trim() || null });
    // Recording an allergy means "no known allergies" is no longer true.
    const profile = await this.deps.repo.getHealthProfile(elderId);
    if (profile?.noKnownAllergies) await this.deps.repo.upsertHealthProfile(elderId, { noKnownAllergies: false });
    await this.deps.audit.log({ actorId: elderId, action: 'ALLERGY_ADDED', targetType: 'ElderAllergy', targetId: allergy.id });
    const safety = await this.onEvent(elderId, 'HEALTH_PROFILE_CHANGED');
    return { ...(await this.getHealthProfile(elderId)), safety };
  }

  async removeAllergy(elderId: string, allergyId: string) {
    const allergy = await this.deps.repo.findAllergy(allergyId);
    if (!allergy || allergy.elderId !== elderId) throw AppError.notFound('Allergy not found');
    await this.deps.repo.deleteAllergy(allergyId);
    await this.deps.audit.log({ actorId: elderId, action: 'ALLERGY_REMOVED', targetType: 'ElderAllergy', targetId: allergyId });
    const safety = await this.onEvent(elderId, 'HEALTH_PROFILE_CHANGED');
    return { ...(await this.getHealthProfile(elderId)), safety };
  }
}
