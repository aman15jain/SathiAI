import type { ClinicalReference } from './clinicalReference';
import { convertAmount } from './normalize';
import { MONITORING_WINDOW_DAYS, type SafetyDose, type SafetyMedicine } from './safetyRules';

/**
 * Actual intake as confirmed by the elder — pure arithmetic over dose rows. A dose only counts
 * as taken when the elder confirmed it (status TAKEN with respondedAt); a reminder, or a dose
 * that was merely scheduled, never does.
 */

export interface MedicineDoseTracking {
  medicineId: string;
  name: string;
  confirmedLast24h: number;
  /** null when the amount per dose isn't recorded. */
  unitsLast24h: number | null;
  doseUnit: string | null;
  takenInWindow: number;
  missedInWindow: number;
  skippedInWindow: number;
  lastConfirmedAt: string | null;
}

export interface IngredientDoseTracking {
  ingredient: string;
  /** null when any contributing dose lacks strength/amount or units can't be combined. */
  amountLast24h: number | null;
  unit: string | null;
  medicines: string[];
}

export interface DoseTracking {
  windowDays: number;
  medicines: MedicineDoseTracking[];
  ingredients: IngredientDoseTracking[];
  note: string;
}

const DAY_MS = 24 * 60 * 60 * 1000;

export function computeDoseTracking(medicines: SafetyMedicine[], doses: SafetyDose[], reference: ClinicalReference, now: Date): DoseTracking {
  const windowStart = now.getTime() - MONITORING_WINDOW_DAYS * DAY_MS;
  const recent = (d: SafetyDose) => d.respondedAt !== null && d.respondedAt.getTime() <= now.getTime() && now.getTime() - d.respondedAt.getTime() <= DAY_MS;

  const perMedicine: MedicineDoseTracking[] = medicines.map((m) => {
    const mine = doses.filter((d) => d.medicineId === m.id);
    const inWindow = mine.filter((d) => d.scheduledFor.getTime() >= windowStart && d.scheduledFor.getTime() <= now.getTime());
    const takenRecent = mine.filter((d) => d.status === 'TAKEN' && recent(d));
    const lastConfirmed = mine
      .filter((d) => d.status === 'TAKEN' && d.respondedAt)
      .sort((a, b) => b.respondedAt!.getTime() - a.respondedAt!.getTime())[0];
    return {
      medicineId: m.id,
      name: m.name,
      confirmedLast24h: takenRecent.length,
      unitsLast24h: m.unitsPerDose === null ? null : takenRecent.length * m.unitsPerDose,
      doseUnit: m.doseUnit,
      takenInWindow: inWindow.filter((d) => d.status === 'TAKEN').length,
      missedInWindow: inWindow.filter((d) => d.status === 'MISSED').length,
      skippedInWindow: inWindow.filter((d) => d.status === 'SKIPPED').length,
      lastConfirmedAt: lastConfirmed?.respondedAt?.toISOString() ?? null,
    };
  });

  const byIngredient = new Map<string, IngredientDoseTracking>();
  const byId = new Map(medicines.map((m) => [m.id, m]));
  for (const d of doses) {
    if (d.status !== 'TAKEN' || !recent(d)) continue;
    const m = byId.get(d.medicineId);
    if (!m) continue;
    for (const ingredient of m.ingredients) {
      const key = reference.canonicalName(ingredient.normalizedName || ingredient.name);
      const entry = byIngredient.get(key) ?? { ingredient: ingredient.name, amountLast24h: 0, unit: ingredient.strengthUnit, medicines: [] };
      if (!entry.medicines.includes(m.name)) entry.medicines.push(m.name);
      if (entry.amountLast24h !== null) {
        const perUnit =
          ingredient.strengthAmount !== null && ingredient.strengthUnit && entry.unit ? convertAmount(ingredient.strengthAmount, ingredient.strengthUnit, entry.unit) : null;
        entry.amountLast24h = perUnit === null || m.unitsPerDose === null ? null : entry.amountLast24h + perUnit * m.unitsPerDose;
      }
      byIngredient.set(key, entry);
    }
  }

  return {
    windowDays: MONITORING_WINDOW_DAYS,
    medicines: perMedicine,
    ingredients: [...byIngredient.values()].map((i) => ({ ...i, unit: i.amountLast24h === null ? null : i.unit })),
    note: 'Counts only doses confirmed as taken. Reminders are not counted as taken.',
  };
}
