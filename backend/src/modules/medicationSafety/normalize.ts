/**
 * Deterministic text and unit normalization for the safety engine. Pure functions, no clinical
 * knowledge: salt forms ("metformin hydrochloride" vs "metformin") are NOT collapsed here — that
 * mapping only comes from a verified reference entry's `synonyms` (see clinicalReference.ts).
 */

/** Lowercase, strip punctuation, collapse whitespace. */
export function normalizeSubstance(name: string): string {
  return name
    .toLowerCase()
    .normalize('NFKD')
    .replace(/[̀-ͯ]/g, '')
    .replace(/[^a-z0-9ऀ-ॿ]+/g, ' ')
    .trim()
    .replace(/\s+/g, ' ');
}

/** Mass units convertible to milligrams. Anything else (ml, IU, units, %) is only comparable
 * with exactly the same unit. */
const MG_PER_UNIT: Record<string, number> = {
  mcg: 0.001,
  ug: 0.001,
  µg: 0.001,
  microgram: 0.001,
  micrograms: 0.001,
  mg: 1,
  milligram: 1,
  milligrams: 1,
  g: 1000,
  gm: 1000,
  gram: 1000,
  grams: 1000,
};

export function normalizeUnit(unit: string): string {
  return unit.trim().toLowerCase().replace(/\.$/, '');
}

/**
 * Converts `amount unit` into `targetUnit`. Returns null when the units can't be compared
 * deterministically (e.g. mg vs ml) — callers must then report the check as not performed,
 * never guess a conversion.
 */
export function convertAmount(amount: number, unit: string, targetUnit: string): number | null {
  const from = normalizeUnit(unit);
  const to = normalizeUnit(targetUnit);
  if (from === to) return amount;
  const fromMg = MG_PER_UNIT[from];
  const toMg = MG_PER_UNIT[to];
  if (fromMg === undefined || toMg === undefined) return null;
  return (amount * fromMg) / toMg;
}

/** Same quantity within floating-point tolerance, after conversion. null if not comparable. */
export function sameQuantity(a: { amount: number; unit: string }, b: { amount: number; unit: string }): boolean | null {
  const converted = convertAmount(a.amount, a.unit, b.unit);
  if (converted === null) return null;
  return Math.abs(converted - b.amount) <= Math.max(1e-9, Math.abs(b.amount) * 1e-6);
}

export function formatQuantity(amount: number, unit: string): string {
  const rounded = Math.round(amount * 1000) / 1000;
  return `${rounded} ${unit}`;
}

/** Whole-word containment: "aspirin" is in "aspirin low dose" but "pen" is not in "penicillin". */
export function containsWord(haystack: string, needle: string): boolean {
  const h = ` ${normalizeSubstance(haystack)} `;
  const n = normalizeSubstance(needle);
  return n.length > 0 && h.includes(` ${n} `);
}
