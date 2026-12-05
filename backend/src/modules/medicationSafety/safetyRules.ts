import type {
  ConcernOrigin,
  ConcernSeverity,
  DoseStatus,
  MedicationConcernType,
  OrganFunction,
  SafetyCheckStatus,
} from '@prisma/client';
import type { ClinicalReference, ResolvedCitation } from './clinicalReference';
import { containsWord, convertAmount, formatQuantity, normalizeSubstance, sameQuantity } from './normalize';

/**
 * The deterministic medication safety engine (pure — no I/O, no clock, no AI).
 *
 * Every rule compares recorded facts with either (a) the elder's own recorded prescription or
 * (b) a VERIFIED clinical reference entry. It never invents a limit: when the data a rule needs
 * is missing, the rule reports itself as not performed / partial in `coverage`, and the overall
 * status becomes INCOMPLETE — never "safe". There is intentionally no SAFE status at all.
 *
 * An LLM is never consulted here and nothing an LLM says can change these results.
 */

// ---------------------------------------------------------------------------------------------
// Input / output types
// ---------------------------------------------------------------------------------------------

export interface SafetyIngredient {
  name: string;
  normalizedName: string;
  strengthAmount: number | null;
  strengthUnit: string | null;
}

export interface SafetyPrescription {
  prescribedName: string | null;
  prescribedStrengthAmount: number | null;
  prescribedStrengthUnit: string | null;
  unitsPerDose: number | null;
  timesPerDay: number | null;
  maxUnitsPerDay: number | null;
}

export interface SafetySchedule {
  timesOfDay: string[];
  daysOfWeek: number[];
  isActive: boolean;
}

export interface SafetyMedicine {
  id: string;
  name: string;
  genericName: string | null;
  brandName: string | null;
  doseUnit: string | null;
  unitsPerDose: number | null;
  ingredients: SafetyIngredient[];
  prescription: SafetyPrescription | null;
  schedules: SafetySchedule[];
}

export interface SafetyDose {
  id: string;
  medicineId: string;
  scheduledFor: Date;
  status: DoseStatus;
  respondedAt: Date | null;
}

export interface SafetyHealthProfile {
  dateOfBirth: Date | null;
  kidneyFunction: OrganFunction;
  liverFunction: OrganFunction;
  noKnownAllergies: boolean;
}

export interface SafetyAllergy {
  substance: string;
  normalizedSubstance: string;
}

export interface SafetyInput {
  /** Active medicines only. */
  medicines: SafetyMedicine[];
  /** Doses from roughly the last week up to now (see MONITORING_WINDOW_DAYS). */
  doses: SafetyDose[];
  healthProfile: SafetyHealthProfile | null;
  allergies: SafetyAllergy[];
  reference: ClinicalReference;
  now: Date;
}

export type SafetyCheckName =
  | 'COMPOSITION'
  | 'DUPLICATE_INGREDIENTS'
  | 'PRESCRIPTION_MATCH'
  | 'DOSE_FREQUENCY'
  | 'DAILY_DOSE_LIMIT'
  | 'CONFIRMED_DOSES'
  | 'ALLERGIES'
  | 'INTERACTIONS'
  | 'HEALTH_CONDITIONS'
  | 'MISSED_DOSES';

/**
 * PERFORMED: ran over everything it applies to.
 * LIMITED: ran, but can only find what the verified reference data contains.
 * PARTIAL: some medicines could not be checked (data missing) — makes the result INCOMPLETE.
 * NOT_PERFORMED: could not run at all — makes the result INCOMPLETE.
 */
export type CoverageStatus = 'PERFORMED' | 'LIMITED' | 'PARTIAL' | 'NOT_PERFORMED';

export interface CheckCoverage {
  check: SafetyCheckName;
  status: CoverageStatus;
  notes: string[];
}

export interface ConcernCandidate {
  type: MedicationConcernType;
  severity: ConcernSeverity;
  origin: ConcernOrigin;
  /** Identifies "the same issue" across checks. */
  fingerprint: string;
  /** Identifies the specific facts behind it; a person's resolution sticks until this changes. */
  eventKey: string;
  medicineId: string | null;
  title: string;
  detail: string;
  evidence: Record<string, unknown>;
}

export interface SafetyEvaluation {
  status: SafetyCheckStatus;
  concerns: ConcernCandidate[];
  coverage: CheckCoverage[];
}

// ---------------------------------------------------------------------------------------------
// Monitoring parameters (documented in docs/medication-safety.md). These are monitoring
// heuristics for *alerting a person*, not clinical limits.
// ---------------------------------------------------------------------------------------------

export const MONITORING_WINDOW_DAYS = 7;
/** Two confirmed doses containing the same ingredient this close together = possible repeat. */
export const REPEAT_DOSE_WINDOW_MINUTES = 60;
export const MISSED_IN_A_ROW_THRESHOLD = 2;
export const MISSED_IN_WINDOW_THRESHOLD = 3;
const CONFIRMED_WINDOW_MS = 24 * 60 * 60 * 1000;

const NO_DOUBLING = "Don't take an extra or double dose to make up for a missed one unless the doctor has said so.";
const ASK_PROFESSIONAL = 'Please check with the doctor or pharmacist.';

// ---------------------------------------------------------------------------------------------
// Engine
// ---------------------------------------------------------------------------------------------

class Evaluation {
  readonly concerns: ConcernCandidate[] = [];
  readonly coverage: CheckCoverage[] = [];

  constructor(readonly input: SafetyInput) {}

  add(c: ConcernCandidate) {
    this.concerns.push(c);
  }

  cover(check: SafetyCheckName, status: CoverageStatus, notes: string[] = []) {
    this.coverage.push({ check, status, notes });
  }

  canonical(ingredient: SafetyIngredient): string {
    return this.input.reference.canonicalName(ingredient.normalizedName || ingredient.name);
  }

  cite(c: { sourceId: string; page?: string; section?: string }): ResolvedCitation {
    return this.input.reference.resolve(c);
  }
}

export function evaluateMedicationSafety(input: SafetyInput): SafetyEvaluation {
  const ev = new Evaluation(input);

  if (input.medicines.length === 0) {
    ev.cover('COMPOSITION', 'PERFORMED', ['No active medicines are recorded.']);
    checkMissedDoses(ev);
    return { status: deriveStatus(ev.concerns.map((c) => c.severity), ev.coverage), concerns: ev.concerns, coverage: ev.coverage };
  }

  checkComposition(ev);
  checkDuplicateIngredients(ev);
  checkPrescriptionMatch(ev);
  checkDoseFrequency(ev);
  checkPlannedDailyLimits(ev);
  checkConfirmedDoses(ev);
  checkAllergies(ev);
  checkInteractions(ev);
  checkHealthConditions(ev);
  checkMissedDoses(ev);

  return { status: deriveStatus(ev.concerns.map((c) => c.severity), ev.coverage), concerns: ev.concerns, coverage: ev.coverage };
}

/** URGENT > CONCERNS_FOUND > INCOMPLETE > NO_ISSUES_DETECTED. Never "safe". */
export function deriveStatus(severities: ConcernSeverity[], coverage: CheckCoverage[]): SafetyCheckStatus {
  if (severities.includes('URGENT')) return 'URGENT';
  if (severities.includes('WARNING')) return 'CONCERNS_FOUND';
  if (severities.includes('INFO')) return 'INCOMPLETE';
  if (coverage.some((c) => c.status === 'PARTIAL' || c.status === 'NOT_PERFORMED')) return 'INCOMPLETE';
  return 'NO_ISSUES_DETECTED';
}

// ---------------------------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------------------------

/** Administrations scheduled on each weekday (0=Sun..6=Sat, IST weekdays), summed over active schedules. */
export function scheduledTimesPerWeekday(medicine: SafetyMedicine): number[] {
  const perDay = [0, 0, 0, 0, 0, 0, 0];
  for (const schedule of medicine.schedules) {
    if (!schedule.isActive) continue;
    for (let d = 0; d < 7; d++) {
      if (schedule.daysOfWeek.length === 0 || schedule.daysOfWeek.includes(d)) perDay[d]! += schedule.timesOfDay.length;
    }
  }
  return perDay;
}

export function maxScheduledTimesPerDay(medicine: SafetyMedicine): number {
  return Math.max(...scheduledTimesPerWeekday(medicine));
}

function medicineLabel(m: SafetyMedicine): string {
  return m.name;
}

function joinNames(names: string[]): string {
  if (names.length <= 1) return names[0] ?? '';
  return `${names.slice(0, -1).join(', ')} and ${names[names.length - 1]}`;
}

function unitLabel(m: SafetyMedicine, units: number): string {
  const unit = m.doseUnit?.trim() || 'dose unit';
  return `${Math.round(units * 1000) / 1000} ${unit}${units === 1 || /s$/.test(unit) ? '' : 's'}`;
}

function ageOn(dateOfBirth: Date, now: Date): number {
  let age = now.getUTCFullYear() - dateOfBirth.getUTCFullYear();
  const beforeBirthday =
    now.getUTCMonth() < dateOfBirth.getUTCMonth() ||
    (now.getUTCMonth() === dateOfBirth.getUTCMonth() && now.getUTCDate() < dateOfBirth.getUTCDate());
  if (beforeBirthday) age -= 1;
  return age;
}

/** Amount of `ingredient` per administration of `m`, in `unit`; null if any input is missing or incomparable. */
function amountPerAdministration(m: SafetyMedicine, ingredient: SafetyIngredient, unit: string): number | null {
  if (ingredient.strengthAmount === null || !ingredient.strengthUnit || m.unitsPerDose === null) return null;
  const perUnit = convertAmount(ingredient.strengthAmount, ingredient.strengthUnit, unit);
  return perUnit === null ? null : perUnit * m.unitsPerDose;
}

// ---------------------------------------------------------------------------------------------
// Checks
// ---------------------------------------------------------------------------------------------

function checkComposition(ev: Evaluation) {
  const notes: string[] = [];
  for (const m of ev.input.medicines) {
    const missing: string[] = [];
    if (m.ingredients.length === 0) missing.push('composition (active ingredients)');
    else {
      const noStrength = m.ingredients.filter((i) => i.strengthAmount === null || !i.strengthUnit).map((i) => i.name);
      if (noStrength.length) missing.push(`strength of ${joinNames(noStrength)}`);
    }
    if (m.unitsPerDose === null) missing.push('amount taken each time');
    if (!m.prescription) missing.push('prescription details');

    if (missing.length) {
      notes.push(`${medicineLabel(m)}: ${missing.join(', ')} not recorded.`);
      ev.add({
        type: 'MISSING_CLINICAL_INFO',
        severity: 'INFO',
        origin: 'CONFIGURATION',
        fingerprint: `missing-info:medicine:${m.id}`,
        eventKey: missing.join('|'),
        medicineId: m.id,
        title: `Some details are missing for ${medicineLabel(m)}`,
        detail: `Not recorded yet: ${missing.join(', ')}. Some safety checks can't be done for this medicine until these are added from the strip or prescription.`,
        evidence: { rule: 'COMPOSITION', missing },
      });
    }
  }
  ev.cover('COMPOSITION', notes.length ? 'PARTIAL' : 'PERFORMED', notes);
}

function checkDuplicateIngredients(ev: Evaluation) {
  const byIngredient = new Map<string, { display: string; medicines: SafetyMedicine[] }>();
  const unchecked: string[] = [];
  for (const m of ev.input.medicines) {
    if (m.ingredients.length === 0) {
      unchecked.push(medicineLabel(m));
      continue;
    }
    for (const ingredient of m.ingredients) {
      const key = ev.canonical(ingredient);
      const group = byIngredient.get(key) ?? { display: ingredient.name, medicines: [] };
      if (!group.medicines.some((x) => x.id === m.id)) group.medicines.push(m);
      byIngredient.set(key, group);
    }
  }

  for (const [key, group] of byIngredient) {
    if (group.medicines.length < 2) continue;
    const ids = group.medicines.map((m) => m.id).sort();
    const names = group.medicines.map(medicineLabel);
    ev.add({
      type: 'DUPLICATE_INGREDIENT',
      severity: 'WARNING',
      origin: 'CONFIGURATION',
      fingerprint: `duplicate:${key}:${ids.join(',')}`,
      eventKey: ids.join(','),
      medicineId: null,
      title: `${joinNames(names)} contain the same ingredient`,
      detail: `${joinNames(names)} all contain ${group.display}. Taking them together may mean taking more ${group.display} than intended. ${ASK_PROFESSIONAL}`,
      evidence: { rule: 'DUPLICATE_INGREDIENT', ingredient: key, medicines: group.medicines.map((m) => ({ id: m.id, name: m.name })) },
    });
  }

  ev.cover(
    'DUPLICATE_INGREDIENTS',
    unchecked.length ? 'PARTIAL' : 'PERFORMED',
    unchecked.length ? [`Not checked (composition not recorded): ${joinNames(unchecked)}.`] : [],
  );
}

function checkPrescriptionMatch(ev: Evaluation) {
  const notes: string[] = [];
  for (const m of ev.input.medicines) {
    const rx = m.prescription;
    if (!rx) {
      notes.push(`${medicineLabel(m)}: no prescription recorded to compare with.`);
      continue;
    }

    if (rx.prescribedName) {
      const candidates = [m.name, m.genericName, m.brandName, ...m.ingredients.map((i) => i.name)].filter((n): n is string => !!n);
      const matches = candidates.some(
        (n) => normalizeSubstance(n) === normalizeSubstance(rx.prescribedName!) || containsWord(n, rx.prescribedName!) || containsWord(rx.prescribedName!, n),
      );
      if (!matches) {
        ev.add({
          type: 'PRESCRIPTION_MISMATCH',
          severity: 'INFO',
          origin: 'CONFIGURATION',
          fingerprint: `rx-name:${m.id}`,
          eventKey: `${normalizeSubstance(rx.prescribedName)}|${candidates.map(normalizeSubstance).join(',')}`,
          medicineId: m.id,
          title: `The name on the prescription is different for ${medicineLabel(m)}`,
          detail: `The prescription says "${rx.prescribedName}", which doesn't match this medicine's name or its recorded ingredients. It may just be a brand vs. generic name — please confirm with the pharmacist that it is the right medicine.`,
          evidence: { rule: 'PRESCRIPTION_NAME', prescribedName: rx.prescribedName, recorded: candidates },
        });
      }
    }

    if (rx.prescribedStrengthAmount !== null && rx.prescribedStrengthUnit) {
      const target =
        m.ingredients.length === 1
          ? m.ingredients[0]
          : m.ingredients.find((i) => rx.prescribedName && (containsWord(rx.prescribedName, i.name) || containsWord(i.name, rx.prescribedName)));
      if (!target || target.strengthAmount === null || !target.strengthUnit) {
        notes.push(`${medicineLabel(m)}: strength on the medicine record isn't available to compare with the prescription.`);
      } else {
        const same = sameQuantity({ amount: target.strengthAmount, unit: target.strengthUnit }, { amount: rx.prescribedStrengthAmount, unit: rx.prescribedStrengthUnit });
        if (same === null) {
          notes.push(`${medicineLabel(m)}: strength units (${target.strengthUnit} vs ${rx.prescribedStrengthUnit}) can't be compared automatically.`);
        } else if (!same) {
          const recorded = formatQuantity(target.strengthAmount, target.strengthUnit);
          const prescribed = formatQuantity(rx.prescribedStrengthAmount, rx.prescribedStrengthUnit);
          ev.add({
            type: 'PRESCRIPTION_MISMATCH',
            severity: 'WARNING',
            origin: 'CONFIGURATION',
            fingerprint: `rx-strength:${m.id}`,
            eventKey: `${recorded}|${prescribed}`,
            medicineId: m.id,
            title: `${medicineLabel(m)}: strength doesn't match the prescription`,
            detail: `The prescription says ${prescribed} of ${target.name}, but the medicine recorded has ${recorded} per ${m.doseUnit ?? 'unit'}. ${ASK_PROFESSIONAL}`,
            evidence: { rule: 'PRESCRIPTION_STRENGTH', ingredient: target.name, recorded, prescribed },
          });
        }
      }
    }

    if (rx.unitsPerDose !== null && m.unitsPerDose !== null && Math.abs(rx.unitsPerDose - m.unitsPerDose) > 1e-9) {
      ev.add({
        type: 'PRESCRIPTION_MISMATCH',
        severity: 'WARNING',
        origin: 'CONFIGURATION',
        fingerprint: `rx-units:${m.id}`,
        eventKey: `${m.unitsPerDose}|${rx.unitsPerDose}`,
        medicineId: m.id,
        title: `${medicineLabel(m)}: amount per dose doesn't match the prescription`,
        detail: `The prescription says ${unitLabel(m, rx.unitsPerDose)} each time, but ${unitLabel(m, m.unitsPerDose)} is recorded. ${ASK_PROFESSIONAL}`,
        evidence: { rule: 'PRESCRIPTION_UNITS', recorded: m.unitsPerDose, prescribed: rx.unitsPerDose },
      });
    }
  }
  ev.cover('PRESCRIPTION_MATCH', notes.length ? 'PARTIAL' : 'PERFORMED', notes);
}

function checkDoseFrequency(ev: Evaluation) {
  const notes: string[] = [];
  for (const m of ev.input.medicines) {
    const rx = m.prescription;
    const scheduled = maxScheduledTimesPerDay(m);
    if (scheduled === 0) {
      notes.push(`${medicineLabel(m)}: no active schedule.`);
      continue;
    }
    if (!rx || rx.timesPerDay === null) {
      notes.push(`${medicineLabel(m)}: prescribed frequency not recorded.`);
    } else if (scheduled !== rx.timesPerDay) {
      const more = scheduled > rx.timesPerDay;
      ev.add({
        type: 'DOSE_FREQUENCY_MISMATCH',
        severity: 'WARNING',
        origin: 'CONFIGURATION',
        fingerprint: `frequency:${m.id}`,
        eventKey: `${scheduled}|${rx.timesPerDay}`,
        medicineId: m.id,
        title: more ? `${medicineLabel(m)} is scheduled more often than prescribed` : `${medicineLabel(m)} is scheduled less often than prescribed`,
        detail: `The schedule has ${scheduled} time${scheduled === 1 ? '' : 's'} a day, but the prescription says ${rx.timesPerDay} time${rx.timesPerDay === 1 ? '' : 's'} a day. ${ASK_PROFESSIONAL}`,
        evidence: { rule: 'DOSE_FREQUENCY', scheduledPerDay: scheduled, prescribedPerDay: rx.timesPerDay },
      });
    }

    if (rx && rx.maxUnitsPerDay !== null) {
      if (m.unitsPerDose === null) {
        notes.push(`${medicineLabel(m)}: amount per dose not recorded, so the prescription's daily maximum can't be checked.`);
      } else {
        const plannedUnits = scheduled * m.unitsPerDose;
        if (plannedUnits > rx.maxUnitsPerDay + 1e-9) {
          ev.add({
            type: 'POSSIBLE_OVERDOSE',
            severity: 'URGENT',
            origin: 'CONFIGURATION',
            fingerprint: `rx-max:planned:${m.id}`,
            eventKey: `${plannedUnits}|${rx.maxUnitsPerDay}`,
            medicineId: m.id,
            title: `${medicineLabel(m)}: the schedule adds up to more than the prescribed daily maximum`,
            detail: `Following this schedule means ${unitLabel(m, plannedUnits)} a day, but the prescription's maximum is ${unitLabel(m, rx.maxUnitsPerDay)} a day. Please contact the doctor or pharmacist before the next dose.`,
            evidence: { rule: 'PRESCRIPTION_MAX_PLANNED', plannedUnitsPerDay: plannedUnits, maxUnitsPerDay: rx.maxUnitsPerDay },
          });
        }
      }
    }
  }
  ev.cover('DOSE_FREQUENCY', notes.length ? 'PARTIAL' : 'PERFORMED', notes);
}

interface IngredientTotal {
  display: string;
  limitUnit: string;
  total: number;
  contributors: { medicineId: string; name: string; amount: number }[];
  incomplete: string[];
}

function checkPlannedDailyLimits(ev: Evaluation) {
  const notes: string[] = [];
  const totals = new Map<string, IngredientTotal>();
  const noVerifiedLimit = new Set<string>();

  for (const m of ev.input.medicines) {
    const times = maxScheduledTimesPerDay(m);
    if (times === 0) continue;
    for (const ingredient of m.ingredients) {
      const key = ev.canonical(ingredient);
      const ref = ev.input.reference.ingredient(key);
      if (!ref?.maxDailyDose) {
        noVerifiedLimit.add(ingredient.name);
        continue;
      }
      const total = totals.get(key) ?? { display: ingredient.name, limitUnit: ref.maxDailyDose.unit, total: 0, contributors: [], incomplete: [] };
      const perAdministration = amountPerAdministration(m, ingredient, ref.maxDailyDose.unit);
      if (perAdministration === null) total.incomplete.push(medicineLabel(m));
      else {
        total.total += perAdministration * times;
        total.contributors.push({ medicineId: m.id, name: m.name, amount: perAdministration * times });
      }
      totals.set(key, total);
    }
  }

  for (const [key, t] of totals) {
    const ref = ev.input.reference.ingredient(key)!;
    const limit = ref.maxDailyDose!;
    if (t.incomplete.length) notes.push(`${t.display}: daily total is incomplete (missing strength or amount per dose for ${joinNames(t.incomplete)}).`);
    if (t.total > limit.amount + 1e-9) {
      ev.add({
        type: 'POSSIBLE_OVERDOSE',
        severity: 'URGENT',
        origin: 'CONFIGURATION',
        fingerprint: `limit:planned:${key}`,
        eventKey: `${t.total}|${limit.amount}${limit.unit}`,
        medicineId: t.contributors.length === 1 ? t.contributors[0]!.medicineId : null,
        title: `The schedule may give more ${t.display} than the verified daily limit`,
        detail: `Following the current schedule adds up to ${formatQuantity(t.total, limit.unit)} of ${t.display} a day (${t.contributors.map((c) => c.name).join(' + ')}). The verified reference gives a maximum of ${formatQuantity(limit.amount, limit.unit)} a day (${limit.population}). Please contact the doctor or pharmacist before the next dose.`,
        evidence: { rule: 'REFERENCE_MAX_PLANNED', ingredient: key, plannedTotal: t.total, unit: limit.unit, limit: limit.amount, population: limit.population, contributors: t.contributors, citation: ev.cite(limit.citation) },
      });
    }
  }

  if (noVerifiedLimit.size) notes.push(`No verified daily limit is available for: ${joinNames([...noVerifiedLimit])}. These were not checked against a maximum.`);
  const anyIngredients = ev.input.medicines.some((m) => m.ingredients.length > 0);
  ev.cover('DAILY_DOSE_LIMIT', !anyIngredients ? 'NOT_PERFORMED' : notes.length ? 'PARTIAL' : 'PERFORMED', anyIngredients ? notes : ['No composition recorded for any medicine.']);
}

function checkConfirmedDoses(ev: Evaluation) {
  const { now } = ev.input;
  const notes = ['Only doses confirmed as taken are counted. A reminder is never counted as a dose taken.'];
  const medicinesById = new Map(ev.input.medicines.map((m) => [m.id, m]));
  const taken = ev.input.doses
    .filter((d) => d.status === 'TAKEN' && d.respondedAt && d.respondedAt.getTime() <= now.getTime() && now.getTime() - d.respondedAt.getTime() <= CONFIRMED_WINDOW_MS)
    .sort((a, b) => a.respondedAt!.getTime() - b.respondedAt!.getTime());

  // 1) Per medicine: more confirmed doses than prescribed, or more units than the prescription's max.
  for (const m of ev.input.medicines) {
    const mine = taken.filter((d) => d.medicineId === m.id);
    if (mine.length === 0) continue;
    const ids = mine.map((d) => d.id);
    const rx = m.prescription;
    if (rx?.timesPerDay != null && mine.length > rx.timesPerDay) {
      ev.add({
        type: 'EXCESS_CONFIRMED_DOSES',
        severity: 'WARNING',
        origin: 'EVENT',
        fingerprint: `excess:${m.id}`,
        eventKey: ids.join(','),
        medicineId: m.id,
        title: `More doses of ${medicineLabel(m)} than prescribed in the last 24 hours`,
        detail: `${mine.length} doses of ${medicineLabel(m)} were confirmed as taken in the last 24 hours, but the prescription says ${rx.timesPerDay} time${rx.timesPerDay === 1 ? '' : 's'} a day. ${ASK_PROFESSIONAL}`,
        evidence: { rule: 'CONFIRMED_COUNT', confirmedDoseIds: ids, prescribedPerDay: rx.timesPerDay },
      });
    }
    if (rx?.maxUnitsPerDay != null && m.unitsPerDose !== null && mine.length * m.unitsPerDose > rx.maxUnitsPerDay + 1e-9) {
      const units = mine.length * m.unitsPerDose;
      ev.add({
        type: 'POSSIBLE_OVERDOSE',
        severity: 'URGENT',
        origin: 'EVENT',
        fingerprint: `rx-max:confirmed:${m.id}`,
        eventKey: ids.join(','),
        medicineId: m.id,
        title: `Possible overdose: ${medicineLabel(m)}`,
        detail: `${unitLabel(m, units)} of ${medicineLabel(m)} were confirmed as taken in the last 24 hours — more than the prescription's maximum of ${unitLabel(m, rx.maxUnitsPerDay)} a day. Contact a doctor now. If there are any worrying symptoms, call 112 or go to the nearest hospital.`,
        evidence: { rule: 'PRESCRIPTION_MAX_CONFIRMED', confirmedDoseIds: ids, confirmedUnits: units, maxUnitsPerDay: rx.maxUnitsPerDay },
      });
    }
  }

  // 2) Per ingredient: cumulative confirmed amount vs a verified daily limit, and repeats close together.
  const byIngredient = new Map<string, { display: string; doses: { dose: SafetyDose; medicine: SafetyMedicine; ingredient: SafetyIngredient }[] }>();
  for (const dose of taken) {
    const m = medicinesById.get(dose.medicineId);
    if (!m) continue;
    for (const ingredient of m.ingredients) {
      const key = ev.canonical(ingredient);
      const group = byIngredient.get(key) ?? { display: ingredient.name, doses: [] };
      group.doses.push({ dose, medicine: m, ingredient });
      byIngredient.set(key, group);
    }
  }

  for (const [key, group] of byIngredient) {
    const ref = ev.input.reference.ingredient(key);
    if (ref?.maxDailyDose) {
      const limit = ref.maxDailyDose;
      let total = 0;
      const incomplete: string[] = [];
      for (const { medicine, ingredient } of group.doses) {
        const amount = amountPerAdministration(medicine, ingredient, limit.unit);
        if (amount === null) incomplete.push(medicine.name);
        else total += amount;
      }
      if (incomplete.length) notes.push(`${group.display}: confirmed total is incomplete (missing strength or amount per dose for ${joinNames([...new Set(incomplete)])}).`);
      if (total > limit.amount + 1e-9) {
        const ids = group.doses.map((d) => d.dose.id);
        ev.add({
          type: 'POSSIBLE_OVERDOSE',
          severity: 'URGENT',
          origin: 'EVENT',
          fingerprint: `limit:confirmed:${key}`,
          eventKey: ids.join(','),
          medicineId: null,
          title: `Possible overdose: ${group.display}`,
          detail: `${formatQuantity(total, limit.unit)} of ${group.display} was confirmed as taken in the last 24 hours, above the verified maximum of ${formatQuantity(limit.amount, limit.unit)} a day (${limit.population}). Contact a doctor now. If there are any worrying symptoms, call 112 or go to the nearest hospital.`,
          evidence: { rule: 'REFERENCE_MAX_CONFIRMED', ingredient: key, confirmedTotal: total, unit: limit.unit, limit: limit.amount, confirmedDoseIds: ids, citation: ev.cite(limit.citation) },
        });
      }
    }

    // Two confirmed doses containing this ingredient within REPEAT_DOSE_WINDOW_MINUTES of each other.
    for (let i = 1; i < group.doses.length; i++) {
      const a = group.doses[i - 1]!;
      const b = group.doses[i]!;
      if (a.dose.id === b.dose.id) continue;
      const minutes = (b.dose.respondedAt!.getTime() - a.dose.respondedAt!.getTime()) / 60_000;
      if (minutes > REPEAT_DOSE_WINDOW_MINUTES) continue;
      const names = [...new Set([a.medicine.name, b.medicine.name])];
      ev.add({
        type: 'EXCESS_CONFIRMED_DOSES',
        severity: 'WARNING',
        origin: 'EVENT',
        fingerprint: `repeat:${key}`,
        eventKey: [a.dose.id, b.dose.id].sort().join(','),
        medicineId: names.length === 1 ? a.medicine.id : null,
        title: `Possible repeated dose of ${group.display}`,
        detail: `Two doses containing ${group.display} (${joinNames(names)}) were confirmed ${Math.round(minutes)} minutes apart. If this was a mistake, don't take any more until a doctor or pharmacist has been asked.`,
        evidence: { rule: 'REPEATED_DOSE', ingredient: key, doseIds: [a.dose.id, b.dose.id], minutesApart: Math.round(minutes) },
      });
      break;
    }
  }

  ev.cover('CONFIRMED_DOSES', 'PERFORMED', notes);
}

function checkAllergies(ev: Evaluation) {
  const { allergies, healthProfile, reference } = ev.input;
  if (allergies.length === 0) {
    if (healthProfile?.noKnownAllergies) ev.cover('ALLERGIES', 'PERFORMED', ['"No known allergies" is recorded.']);
    else ev.cover('ALLERGIES', 'NOT_PERFORMED', ['Allergies have not been recorded.']);
    return;
  }

  const notes = ['Allergy groups (such as drug classes) are only recognised for ingredients with verified reference data.'];
  const unchecked: string[] = [];
  for (const m of ev.input.medicines) {
    if (m.ingredients.length === 0) unchecked.push(medicineLabel(m));
    for (const allergy of allergies) {
      const hit =
        m.ingredients.find((i) => {
          const ref = reference.ingredient(i.normalizedName || i.name);
          const groups = (ref?.allergyGroups ?? []).map(normalizeSubstance);
          return (
            containsWord(i.name, allergy.substance) ||
            containsWord(allergy.substance, i.name) ||
            groups.includes(allergy.normalizedSubstance) ||
            (ref !== null && [ref.name, ...ref.synonyms].some((s) => normalizeSubstance(s) === allergy.normalizedSubstance))
          );
        }) ?? (containsWord(m.name, allergy.substance) ? { name: m.name } : undefined);
      if (!hit) continue;
      ev.add({
        type: 'ALLERGY_MATCH',
        severity: 'URGENT',
        origin: 'CONFIGURATION',
        fingerprint: `allergy:${allergy.normalizedSubstance}:${m.id}`,
        eventKey: `${allergy.normalizedSubstance}|${hit.name}`,
        medicineId: m.id,
        title: `${medicineLabel(m)} may match a recorded allergy`,
        detail: `An allergy to "${allergy.substance}" is recorded, and ${medicineLabel(m)} contains or is named ${hit.name}. Please contact the doctor or pharmacist before taking it.`,
        evidence: { rule: 'ALLERGY', allergy: allergy.substance, matched: hit.name },
      });
    }
  }
  if (unchecked.length) notes.push(`Matched by medicine name only (composition not recorded): ${joinNames(unchecked)}.`);
  ev.cover('ALLERGIES', unchecked.length ? 'PARTIAL' : 'LIMITED', notes);
}

function checkInteractions(ev: Evaluation) {
  const { reference } = ev.input;
  const entries: { key: string; display: string; medicine: SafetyMedicine }[] = [];
  for (const m of ev.input.medicines) for (const i of m.ingredients) entries.push({ key: ev.canonical(i), display: i.name, medicine: m });

  const distinct = new Set(entries.map((e) => e.key));
  if (distinct.size < 2) {
    ev.cover('INTERACTIONS', ev.input.medicines.some((m) => m.ingredients.length === 0) ? 'PARTIAL' : 'PERFORMED', ['Fewer than two different ingredients are recorded.']);
    return;
  }
  if (!reference.hasAnyInteractionData()) {
    ev.cover('INTERACTIONS', 'NOT_PERFORMED', ['No verified interaction data is loaded, so interactions could not be checked.']);
    return;
  }

  const seen = new Set<string>();
  for (let i = 0; i < entries.length; i++) {
    for (let j = i + 1; j < entries.length; j++) {
      const a = entries[i]!;
      const b = entries[j]!;
      if (a.medicine.id === b.medicine.id || a.key === b.key) continue;
      const pairKey = [a.key, b.key].sort().join('+');
      if (seen.has(pairKey)) continue;
      seen.add(pairKey);
      const interaction = reference.interaction(a.key, b.key);
      if (!interaction) continue;
      ev.add({
        type: 'POSSIBLE_INTERACTION',
        severity: 'WARNING',
        origin: 'CONFIGURATION',
        fingerprint: `interaction:${pairKey}`,
        eventKey: `${a.medicine.id}|${b.medicine.id}|${interaction.severity}`,
        medicineId: null,
        title: `Possible interaction: ${a.display} and ${b.display}`,
        detail: `${a.medicine.name} (${a.display}) and ${b.medicine.name} (${b.display}): ${interaction.description} (${interaction.severity.toLowerCase()} interaction in the verified reference). ${ASK_PROFESSIONAL} Don't stop either medicine without medical advice.`,
        evidence: { rule: 'INTERACTION', ingredients: [a.key, b.key], severity: interaction.severity, citation: ev.cite(interaction.citation) },
      });
    }
  }
  const notes = ['Only interactions listed in the verified reference can be found. A pair that is not listed is not confirmed to be safe.'];
  if (ev.input.medicines.some((m) => m.ingredients.length === 0)) {
    ev.cover('INTERACTIONS', 'PARTIAL', [...notes, 'Medicines without recorded composition were not checked.']);
  } else ev.cover('INTERACTIONS', 'LIMITED', notes);
}

function checkHealthConditions(ev: Evaluation) {
  const { healthProfile, allergies, reference, now } = ev.input;
  const missing: string[] = [];
  if (!healthProfile?.dateOfBirth) missing.push('date of birth');
  if (!healthProfile || healthProfile.kidneyFunction === 'UNKNOWN') missing.push('kidney function');
  if (!healthProfile || healthProfile.liverFunction === 'UNKNOWN') missing.push('liver function');
  if (allergies.length === 0 && !healthProfile?.noKnownAllergies) missing.push('allergies');

  if (missing.length) {
    ev.add({
      type: 'MISSING_CLINICAL_INFO',
      severity: 'INFO',
      origin: 'CONFIGURATION',
      fingerprint: 'missing-info:health-profile',
      eventKey: missing.join('|'),
      medicineId: null,
      title: 'Some health details are missing',
      detail: `Not recorded yet: ${missing.join(', ')}. Missing details are never assumed to be normal, so some checks can't be done until they are added.`,
      evidence: { rule: 'HEALTH_PROFILE', missing },
    });
  }

  const notes: string[] = [];
  const kidneyImpaired = healthProfile?.kidneyFunction === 'IMPAIRED';
  const liverImpaired = healthProfile?.liverFunction === 'IMPAIRED';
  const age = healthProfile?.dateOfBirth ? ageOn(healthProfile.dateOfBirth, now) : null;
  const noGuidance = new Set<string>();

  for (const m of ev.input.medicines) {
    for (const ingredient of m.ingredients) {
      const key = ev.canonical(ingredient);
      const ref = reference.ingredient(key);
      const caution = (kind: 'renal' | 'hepatic' | 'older-adult', note: string, citation: { sourceId: string; page?: string; section?: string }, reason: string) =>
        ev.add({
          type: 'HEALTH_CONDITION_CAUTION',
          severity: 'WARNING',
          origin: 'CONFIGURATION',
          fingerprint: `${kind}:${key}:${m.id}`,
          eventKey: `${kind}|${key}`,
          medicineId: m.id,
          title: `${medicineLabel(m)}: caution because of ${reason}`,
          detail: `${note} ${ASK_PROFESSIONAL}`,
          evidence: { rule: `CONDITION_${kind.toUpperCase()}`, ingredient: key, citation: ev.cite(citation) },
        });

      if (kidneyImpaired) {
        if (ref?.renalCaution) caution('renal', ref.renalCaution.note, ref.renalCaution.citation, 'reduced kidney function');
        else noGuidance.add(ingredient.name);
      }
      if (liverImpaired) {
        if (ref?.hepaticCaution) caution('hepatic', ref.hepaticCaution.note, ref.hepaticCaution.citation, 'reduced liver function');
        else noGuidance.add(ingredient.name);
      }
      if (age !== null && ref?.olderAdultCaution && age >= ref.olderAdultCaution.minAge) {
        caution('older-adult', ref.olderAdultCaution.note, ref.olderAdultCaution.citation, `age (${age})`);
      }
    }
  }
  if (noGuidance.size) notes.push(`No verified kidney/liver guidance is available for: ${joinNames([...noGuidance])}.`);
  if (missing.length) notes.push(`Not recorded: ${missing.join(', ')}.`);
  ev.cover('HEALTH_CONDITIONS', missing.length || noGuidance.size ? 'PARTIAL' : 'LIMITED', notes);
}

function checkMissedDoses(ev: Evaluation) {
  const { now } = ev.input;
  const windowStart = now.getTime() - MONITORING_WINDOW_DAYS * CONFIRMED_WINDOW_MS;
  const names = new Map(ev.input.medicines.map((m) => [m.id, m.name]));
  const byMedicine = new Map<string, SafetyDose[]>();
  for (const d of ev.input.doses) {
    if (d.scheduledFor.getTime() > now.getTime() || d.scheduledFor.getTime() < windowStart) continue;
    if (d.status !== 'TAKEN' && d.status !== 'SKIPPED' && d.status !== 'MISSED') continue;
    byMedicine.set(d.medicineId, [...(byMedicine.get(d.medicineId) ?? []), d]);
  }

  for (const [medicineId, doses] of byMedicine) {
    doses.sort((a, b) => a.scheduledFor.getTime() - b.scheduledFor.getTime());
    const missed = doses.filter((d) => d.status === 'MISSED');
    let inARow = 0;
    for (let i = doses.length - 1; i >= 0 && doses[i]!.status === 'MISSED'; i--) inARow++;
    if (inARow < MISSED_IN_A_ROW_THRESHOLD && missed.length < MISSED_IN_WINDOW_THRESHOLD) continue;

    const name = names.get(medicineId) ?? 'a medicine';
    const latest = missed[missed.length - 1]!;
    ev.add({
      type: 'REPEATED_MISSED_DOSES',
      severity: 'WARNING',
      origin: 'EVENT',
      fingerprint: `missed:${medicineId}`,
      eventKey: latest.id,
      medicineId,
      title: `Several missed doses of ${name}`,
      detail: `${missed.length} dose${missed.length === 1 ? '' : 's'} of ${name} ${missed.length === 1 ? 'was' : 'were'} missed in the last ${MONITORING_WINDOW_DAYS} days${inARow >= 2 ? ` (${inARow} in a row)` : ''}. Please check in, and ask the doctor or pharmacist what to do. ${NO_DOUBLING}`,
      evidence: { rule: 'MISSED_DOSES', missedCount: missed.length, missedInARow: inARow, windowDays: MONITORING_WINDOW_DAYS, latestMissedDoseId: latest.id },
    });
  }
  ev.cover('MISSED_DOSES', 'PERFORMED', [`Looks at the last ${MONITORING_WINDOW_DAYS} days.`]);
}
