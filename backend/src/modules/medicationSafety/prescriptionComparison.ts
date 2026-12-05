import { containsWord, formatQuantity, sameQuantity } from './normalize';
import { maxScheduledTimesPerDay, type SafetyMedicine } from './safetyRules';

/**
 * Side-by-side "prescribed vs. recorded" view for one medicine. Pure display data built from the
 * same facts the safety rules use; `matches` is null whenever the two can't be compared
 * deterministically (something not recorded, or incomparable units) — never assumed to match.
 */

export interface ComparisonRow {
  field: 'NAME' | 'STRENGTH' | 'AMOUNT_PER_DOSE' | 'TIMES_PER_DAY' | 'DAILY_MAXIMUM';
  label: string;
  prescribed: string | null;
  recorded: string | null;
  matches: boolean | null;
}

export interface PrescriptionComparison {
  hasPrescription: boolean;
  prescriberName: string | null;
  prescribedOn: string | null;
  rows: ComparisonRow[];
}

function units(amount: number, unit: string | null): string {
  const u = unit?.trim() || 'unit';
  return `${Math.round(amount * 1000) / 1000} ${u}${amount === 1 || /s$/.test(u) ? '' : 's'}`;
}

export function buildPrescriptionComparison(
  m: SafetyMedicine,
  extra: { prescriberName?: string | null; prescribedOn?: Date | null } = {},
): PrescriptionComparison {
  const rx = m.prescription;
  const scheduled = maxScheduledTimesPerDay(m);
  const rows: ComparisonRow[] = [];

  const nameCandidates = [m.name, m.genericName, m.brandName, ...m.ingredients.map((i) => i.name)].filter((n): n is string => !!n);
  rows.push({
    field: 'NAME',
    label: 'Medicine',
    prescribed: rx?.prescribedName ?? null,
    recorded: [m.name, m.genericName && m.genericName !== m.name ? `(${m.genericName})` : null].filter(Boolean).join(' '),
    matches: rx?.prescribedName ? nameCandidates.some((n) => containsWord(n, rx.prescribedName!) || containsWord(rx.prescribedName!, n)) : null,
  });

  const single = m.ingredients.length === 1 ? m.ingredients[0]! : null;
  const recordedStrength =
    m.ingredients.length === 0
      ? null
      : m.ingredients
          .map((i) => (i.strengthAmount !== null && i.strengthUnit ? `${i.name} ${formatQuantity(i.strengthAmount, i.strengthUnit)}` : `${i.name} (strength not recorded)`))
          .join(' + ');
  const prescribedStrength =
    rx?.prescribedStrengthAmount != null && rx.prescribedStrengthUnit ? formatQuantity(rx.prescribedStrengthAmount, rx.prescribedStrengthUnit) : null;
  rows.push({
    field: 'STRENGTH',
    label: `Strength (per ${m.doseUnit ?? 'unit'})`,
    prescribed: prescribedStrength,
    recorded: recordedStrength,
    matches:
      prescribedStrength && single && single.strengthAmount !== null && single.strengthUnit
        ? sameQuantity({ amount: single.strengthAmount, unit: single.strengthUnit }, { amount: rx!.prescribedStrengthAmount!, unit: rx!.prescribedStrengthUnit! })
        : null,
  });

  rows.push({
    field: 'AMOUNT_PER_DOSE',
    label: 'Amount each time',
    prescribed: rx?.unitsPerDose != null ? units(rx.unitsPerDose, m.doseUnit) : null,
    recorded: m.unitsPerDose !== null ? units(m.unitsPerDose, m.doseUnit) : null,
    matches: rx?.unitsPerDose != null && m.unitsPerDose !== null ? Math.abs(rx.unitsPerDose - m.unitsPerDose) < 1e-9 : null,
  });

  rows.push({
    field: 'TIMES_PER_DAY',
    label: 'Times a day',
    prescribed: rx?.timesPerDay != null ? String(rx.timesPerDay) : null,
    recorded: scheduled > 0 ? `${scheduled} (scheduled)` : null,
    matches: rx?.timesPerDay != null && scheduled > 0 ? rx.timesPerDay === scheduled : null,
  });

  const plannedUnits = m.unitsPerDose !== null && scheduled > 0 ? scheduled * m.unitsPerDose : null;
  rows.push({
    field: 'DAILY_MAXIMUM',
    label: 'Daily maximum',
    prescribed: rx?.maxUnitsPerDay != null ? units(rx.maxUnitsPerDay, m.doseUnit) : null,
    recorded: plannedUnits !== null ? `${units(plannedUnits, m.doseUnit)} a day as scheduled` : null,
    matches: rx?.maxUnitsPerDay != null && plannedUnits !== null ? plannedUnits <= rx.maxUnitsPerDay + 1e-9 : null,
  });

  return {
    hasPrescription: rx !== null,
    prescriberName: extra.prescriberName ?? null,
    prescribedOn: extra.prescribedOn ? extra.prescribedOn.toISOString().slice(0, 10) : null,
    rows,
  };
}
