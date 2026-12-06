import { randomUUID } from 'node:crypto';
import type { Prisma } from '@prisma/client';
import { resolveElderScope, type FamilyAccessCheck } from '../../common/access/elderScope';
import type { AuditLogger } from '../../common/audit/auditLog';
import { AppError } from '../../common/errors/AppError';
import type { AuthContext } from '../../common/middleware/authenticate';
import { addDays, dayKey, startOfDay } from '../../common/utils/dateRange';
import { HEALTH_METRICS } from '../wearables/healthMetrics';
import { computeHealthSummary } from '../wearables/healthSummary';
import { DEMO_LABEL } from '../wearables/wearables.service';
import type { HealthRecordRow, WearablesRepository } from '../wearables/wearables.types';

/**
 * Health Tracker: the vitals an elder or a family member writes down (blood pressure, blood
 * sugar, heart rate, temperature, SpO2) together with what a connected smartwatch recorded.
 *
 * - Data lives in the wearables module's health_records table. Hand-typed readings are rows with
 *   platform MANUAL and origin REAL; one entry (one row, or two for blood pressure) shares
 *   externalId = the entry id. Device data is read exactly as the wearables module does: REAL
 *   records normally, only the labelled synthetic DEMO records when WEARABLE_DEMO_MODE is on.
 *   Hand-typed readings are always real and are shown in both modes, each labelled by source.
 * - Access: the elder sees and edits their own record. A caregiver needs an ACCEPTED family link
 *   AND the elder's own choice to share health data (Wearables → sharing), the same consent the
 *   wearables screens use. A caregiver may add readings and change or remove the ones they added;
 *   only the elder can change or remove anyone's. Device readings are never edited here.
 * - Values are shown as recorded. Nothing is classified as normal or abnormal, and a day without
 *   readings is a gap, never a zero (see wearables/healthMetrics.ts).
 */

export const TRACKER_KINDS = ['BLOOD_PRESSURE', 'BLOOD_GLUCOSE', 'HEART_RATE', 'BODY_TEMPERATURE', 'BLOOD_OXYGEN'] as const;
export type TrackerKind = (typeof TRACKER_KINDS)[number];

const SYS = 'BLOOD_PRESSURE_SYSTOLIC';
const DIA = 'BLOOD_PRESSURE_DIASTOLIC';
const SINGLE_METRIC: Record<Exclude<TrackerKind, 'BLOOD_PRESSURE'>, string> = {
  BLOOD_GLUCOSE: 'BLOOD_GLUCOSE',
  HEART_RATE: 'HEART_RATE',
  BODY_TEMPERATURE: 'BODY_TEMPERATURE',
  BLOOD_OXYGEN: 'BLOOD_OXYGEN',
};
const VITAL_METRICS = [SYS, DIA, 'BLOOD_GLUCOSE', 'HEART_RATE', 'BODY_TEMPERATURE', 'BLOOD_OXYGEN'];
/** Device readings that are spot measurements, so each is worth listing as a log entry. Heart
 * rate and SpO2 from a watch arrive every few minutes: they appear in cards and trends instead. */
const DEVICE_LOG_METRICS = [SYS, DIA, 'BLOOD_GLUCOSE', 'BODY_TEMPERATURE'];

/** Values a person could actually have; anything else is a typing mistake. Not a medical judgement. */
export const PLAUSIBLE = {
  systolic: [50, 260],
  diastolic: [30, 160],
  BLOOD_GLUCOSE: [20, 600],
  HEART_RATE: [25, 250],
  BODY_TEMPERATURE: [30, 45],
  BLOOD_OXYGEN: [50, 100],
} as const;

const MAX_FUTURE_MS = 5 * 60_000;
const MAX_AGE_DAYS = 365;
const LOG_WINDOW_DAYS = 90;

export type ReadingSource = 'MANUAL' | 'DEVICE' | 'DEMO';

export interface ReadingView {
  value: number;
  unit: string;
  measuredAt: string;
  source: ReadingSource;
  sourceName: string | null;
}

export interface BloodPressureView {
  systolic: number;
  diastolic: number;
  unit: 'mmHg';
  measuredAt: string;
  source: ReadingSource;
  sourceName: string | null;
}

export interface HealthLogView {
  id: string;
  kind: TrackerKind;
  value: number | null;
  systolic: number | null;
  diastolic: number | null;
  unit: string;
  measuredAt: string;
  source: ReadingSource;
  sourceName: string | null;
  note: string | null;
  enteredBy: { id: string; name: string | null; role: 'ELDER' | 'CAREGIVER' } | null;
  editable: boolean;
}

export interface ManualEntryInput {
  kind: TrackerKind;
  value?: number;
  systolic?: number;
  diastolic?: number;
  measuredAt: Date;
  note?: string | null;
}

export interface ManualEntryUpdate {
  value?: number;
  systolic?: number;
  diastolic?: number;
  measuredAt?: Date;
  note?: string | null;
}

interface EntryMeta {
  entryId: string;
  kind: TrackerKind;
  enteredById: string;
  enteredByRole: 'ELDER' | 'CAREGIVER';
  enteredByName: string | null;
  note: string | null;
}

export interface HealthTrackerDeps {
  repo: WearablesRepository;
  family: FamilyAccessCheck;
  audit: AuditLogger;
  /** The elder's name and photo version, and the name of whoever enters a reading. */
  people: { profile(userId: string): Promise<{ fullName: string | null; photoUpdatedAt: string | null } | null> };
  /** Date of birth from the medication-safety health profile, for the age shown on the card. */
  birthDates: { dateOfBirth(elderId: string): Promise<Date | null> };
  demoMode: boolean;
  /** Demo mode: makes sure the synthetic watch data is stored before it is read. */
  ensureDemoData?: (elderId: string) => Promise<void>;
  now?: () => Date;
}

interface Viewer {
  elderId: string;
  userId: string;
  role: 'ELDER' | 'CAREGIVER';
  canView: boolean;
}

const round1 = (n: number) => Math.round(n * 10) / 10;
const mean = (xs: number[]) => (xs.length ? round1(xs.reduce((a, b) => a + b, 0) / xs.length) : null);

function metaOf(r: HealthRecordRow): EntryMeta | null {
  const m = r.metadata as Partial<EntryMeta> | null;
  return m && typeof m.entryId === 'string' ? (m as EntryMeta) : null;
}

export class HealthTrackerService {
  private readonly now: () => Date;

  constructor(private readonly deps: HealthTrackerDeps) {
    this.now = deps.now ?? (() => new Date());
  }

  private get deviceOrigin() {
    return this.deps.demoMode ? ('DEMO' as const) : ('REAL' as const);
  }

  private sourceOf(r: HealthRecordRow): ReadingSource {
    if (r.platform === 'MANUAL') return 'MANUAL';
    return r.origin === 'DEMO' ? 'DEMO' : 'DEVICE';
  }

  /** Which elder, and whether this viewer may see their health readings. */
  async viewer(auth: AuthContext, requestedElderId: string | undefined): Promise<Viewer> {
    const elderId = await resolveElderScope(auth, requestedElderId, this.deps.family);
    if (auth.role === 'ELDER') return { elderId, userId: auth.userId, role: 'ELDER', canView: true };
    const settings = await this.deps.repo.getSettings(elderId);
    return { elderId, userId: auth.userId, role: 'CAREGIVER', canView: !!settings?.shareWithCaregivers };
  }

  private assertCanView(v: Viewer) {
    if (!v.canView) throw AppError.forbidden('This elder has not shared their health readings with caregivers.');
  }

  /** Device readings for the window (never hand-typed rows) and hand-typed readings, separately. */
  private async readings(elderId: string, from: Date, to: Date, metrics: string[]) {
    const [device, manual] = await Promise.all([
      this.deps.repo.listRecords(elderId, this.deviceOrigin, from, to, metrics),
      this.deps.repo.listManualRecords(elderId, from, to, metrics),
    ]);
    return { device: device.filter((r) => r.platform !== 'MANUAL'), manual };
  }

  async overview(v: Viewer, days: 7 | 30) {
    if (v.canView) await this.deps.ensureDemoData?.(v.elderId);
    const now = this.now();
    const [person, dob, connections] = await Promise.all([
      this.deps.people.profile(v.elderId),
      this.deps.birthDates.dateOfBirth(v.elderId),
      this.deps.repo.listConnections(v.elderId),
    ]);
    const visible = connections.filter((c) => c.status === 'CONNECTED' && (this.deps.demoMode ? c.platform === 'DEMO' : c.platform !== 'DEMO' && c.platform !== 'MANUAL'));
    const lastSyncAt = visible.map((c) => c.lastSyncAt?.toISOString()).filter((x): x is string => !!x).sort().pop() ?? null;
    const base = {
      elder: {
        id: v.elderId,
        name: person?.fullName ?? null,
        age: dob ? ageOn(dob, now) : null,
        photoUpdatedAt: person?.photoUpdatedAt ?? null,
      },
      access: {
        canView: v.canView,
        canAdd: v.canView,
        reason: v.canView ? null : ('NOT_SHARED' as const),
      },
      days,
      demoMode: this.deps.demoMode,
      demoLabel: this.deps.demoMode ? DEMO_LABEL : null,
      wearable: { connected: visible.length > 0, platforms: visible.map((c) => c.platform), lastSyncAt },
    };
    if (!v.canView) return { ...base, vitals: null, trends: null, smartwatch: null };

    const from = startOfDay(addDays(now, -(Math.max(days, 2) - 1)));
    const { device, manual } = await this.readings(v.elderId, from, now, VITAL_METRICS);
    const all = [...device, ...manual].sort((a, b) => a.endTime.getTime() - b.endTime.getTime());

    const latestOf = (metric: string): ReadingView | null => {
      const r = [...all].reverse().find((x) => x.metricType === metric);
      return r ? { value: r.value, unit: r.unit, measuredAt: r.endTime.toISOString(), source: this.sourceOf(r), sourceName: r.sourceName } : null;
    };
    const pairs = bloodPressurePairs(all);
    const lastBp = pairs[pairs.length - 1];

    // Trends: one point per day (the day's average), null on a day with no readings.
    const firstDay = startOfDay(addDays(now, -(days - 1)));
    const keys = Array.from({ length: days }, (_, i) => dayKey(addDays(firstDay, i)));
    const byDay = (metric: string) => {
      const m = new Map<string, number[]>();
      for (const r of all) {
        if (r.metricType !== metric || r.startTime < firstDay) continue;
        const k = dayKey(r.startTime);
        m.set(k, [...(m.get(k) ?? []), r.value]);
      }
      return keys.map((date) => ({ date, value: mean(m.get(date) ?? []) }));
    };
    const sys = byDay(SYS);
    const dia = byDay(DIA);

    // The smartwatch panel: device data only, summarised the way the wearables screens do.
    const deviceRecent = await this.deps.repo.listRecords(v.elderId, this.deviceOrigin, addDays(now, -2), now);
    const summary = computeHealthSummary(
      deviceRecent.filter((r) => r.platform !== 'MANUAL'),
      now,
      1,
    );
    const deviceLatest = (metric: 'HEART_RATE' | 'BLOOD_OXYGEN'): ReadingView | null => {
      const r = summary.latest[metric];
      return r ? { value: r.value, unit: r.unit, measuredAt: r.measuredAt, source: this.deps.demoMode ? 'DEMO' : 'DEVICE', sourceName: r.source } : null;
    };

    return {
      ...base,
      vitals: {
        bloodPressure: lastBp
          ? { systolic: lastBp.systolic, diastolic: lastBp.diastolic, unit: 'mmHg' as const, measuredAt: lastBp.measuredAt.toISOString(), source: lastBp.source, sourceName: lastBp.sourceName }
          : null,
        bloodGlucose: latestOf('BLOOD_GLUCOSE'),
        heartRate: latestOf('HEART_RATE'),
        bodyTemperature: latestOf('BODY_TEMPERATURE'),
        bloodOxygen: latestOf('BLOOD_OXYGEN'),
      },
      trends: {
        bloodPressure: keys.map((date, i) => ({ date, systolic: sys[i]!.value, diastolic: dia[i]!.value })),
        bloodGlucose: byDay('BLOOD_GLUCOSE'),
        heartRate: byDay('HEART_RATE'),
        bodyTemperature: byDay('BODY_TEMPERATURE'),
      },
      smartwatch: {
        heartRate: deviceLatest('HEART_RATE'),
        bloodOxygen: deviceLatest('BLOOD_OXYGEN'),
        steps: summary.today.steps,
        walkingMinutes: summary.today.walkingMinutes,
        sleepMinutes: summary.lastSleep?.totalMinutes ?? null,
        sleepEndedAt: summary.lastSleep?.end ?? null,
      },
    };
  }

  /** Newest first: every hand-typed entry, plus spot readings from devices. */
  async logs(v: Viewer, options: { before?: Date; limit: number }): Promise<{ logs: HealthLogView[]; hasMore: boolean }> {
    this.assertCanView(v);
    const now = this.now();
    const to = options.before ? new Date(Math.min(options.before.getTime() - 1, now.getTime())) : now;
    const from = addDays(now, -LOG_WINDOW_DAYS);
    const { device, manual } = await this.readings(v.elderId, from, to, VITAL_METRICS);

    const views: HealthLogView[] = [];
    // Hand-typed entries, one per entry id.
    const entries = new Map<string, HealthRecordRow[]>();
    for (const r of manual) {
      const id = r.externalId ?? r.id;
      entries.set(id, [...(entries.get(id) ?? []), r]);
    }
    for (const [id, rows] of entries) {
      const view = this.entryView(id, rows, v);
      if (view) views.push(view);
    }
    // Device spot readings.
    const deviceSpots = device.filter((r) => DEVICE_LOG_METRICS.includes(r.metricType));
    for (const p of bloodPressurePairs(deviceSpots)) {
      views.push({
        id: `device:${p.id}`,
        kind: 'BLOOD_PRESSURE',
        value: null,
        systolic: p.systolic,
        diastolic: p.diastolic,
        unit: 'mmHg',
        measuredAt: p.measuredAt.toISOString(),
        source: p.source,
        sourceName: p.sourceName,
        note: null,
        enteredBy: null,
        editable: false,
      });
    }
    for (const r of deviceSpots.filter((x) => x.metricType === 'BLOOD_GLUCOSE' || x.metricType === 'BODY_TEMPERATURE')) {
      views.push({
        id: `device:${r.id}`,
        kind: r.metricType as TrackerKind,
        value: r.value,
        systolic: null,
        diastolic: null,
        unit: r.unit,
        measuredAt: r.endTime.toISOString(),
        source: this.sourceOf(r),
        sourceName: r.sourceName,
        note: null,
        enteredBy: null,
        editable: false,
      });
    }
    views.sort((a, b) => b.measuredAt.localeCompare(a.measuredAt) || a.id.localeCompare(b.id));
    return { logs: views.slice(0, options.limit), hasMore: views.length > options.limit };
  }

  private entryView(id: string, rows: HealthRecordRow[], v: Viewer): HealthLogView | null {
    const meta = rows.map(metaOf).find((m) => m !== null) ?? null;
    const first = rows[0];
    if (!first) return null;
    const kind = meta?.kind ?? (first.metricType === SYS || first.metricType === DIA ? 'BLOOD_PRESSURE' : (first.metricType as TrackerKind));
    const sys = rows.find((r) => r.metricType === SYS);
    const dia = rows.find((r) => r.metricType === DIA);
    if (kind === 'BLOOD_PRESSURE' && (!sys || !dia)) return null;
    return {
      id,
      kind,
      value: kind === 'BLOOD_PRESSURE' ? null : first.value,
      systolic: sys?.value ?? null,
      diastolic: dia?.value ?? null,
      unit: kind === 'BLOOD_PRESSURE' ? 'mmHg' : first.unit,
      measuredAt: first.startTime.toISOString(),
      source: 'MANUAL',
      sourceName: first.sourceName,
      note: meta?.note ?? null,
      enteredBy: meta ? { id: meta.enteredById, name: meta.enteredByName, role: meta.enteredByRole } : null,
      editable: this.mayChange(v, meta),
    };
  }

  /** The elder can change any hand-typed reading; a caregiver only the ones they entered. */
  private mayChange(v: Viewer, meta: EntryMeta | null): boolean {
    if (!v.canView) return false;
    if (v.role === 'ELDER') return true;
    return meta?.enteredById === v.userId;
  }

  async addEntry(v: Viewer, input: ManualEntryInput): Promise<HealthLogView> {
    this.assertCanView(v);
    checkValues(input.kind, input);
    const measuredAt = this.checkTime(input.measuredAt);
    const now = this.now();
    const entryId = randomUUID();
    const meta: EntryMeta = {
      entryId,
      kind: input.kind,
      enteredById: v.userId,
      enteredByRole: v.role,
      enteredByName: v.role === 'ELDER' ? null : ((await this.deps.people.profile(v.userId))?.fullName ?? null),
      note: cleanNote(input.note),
    };
    const rows = metricValues(input.kind, input).map(({ metric, value }) => ({
      elderId: v.elderId,
      origin: 'REAL' as const,
      platform: 'MANUAL' as const,
      metricType: metric,
      value,
      unit: HEALTH_METRICS[metric as keyof typeof HEALTH_METRICS].unit,
      startTime: measuredAt,
      endTime: measuredAt,
      sourceName: 'Entered manually',
      sourceDevice: null,
      externalId: entryId,
      dedupeKey: `MANUAL:${entryId}:${metric}`,
      metadata: meta as unknown as Prisma.InputJsonValue,
      syncedAt: now,
      replaceExisting: false,
    }));
    await this.deps.repo.saveRecords(rows);
    await this.deps.audit.log({ actorId: v.userId, action: 'HEALTH_RECORD_ADDED', targetType: 'HealthRecord', targetId: entryId, metadata: { elderId: v.elderId, kind: input.kind } });
    const saved = await this.deps.repo.findManualEntry(v.elderId, entryId);
    return this.entryView(entryId, saved, v)!;
  }

  async updateEntry(v: Viewer, entryId: string, input: ManualEntryUpdate): Promise<HealthLogView> {
    this.assertCanView(v);
    const rows = await this.requireEntry(v, entryId);
    const meta = rows.map(metaOf).find((m) => m !== null)!;
    const current = this.entryView(entryId, rows, v)!;
    const next = {
      value: input.value ?? current.value ?? undefined,
      systolic: input.systolic ?? current.systolic ?? undefined,
      diastolic: input.diastolic ?? current.diastolic ?? undefined,
    };
    checkValues(meta.kind, next);
    const measuredAt = input.measuredAt ? this.checkTime(input.measuredAt) : new Date(current.measuredAt);
    const newMeta: EntryMeta = { ...meta, note: input.note === undefined ? meta.note : cleanNote(input.note) };
    const values = new Map(metricValues(meta.kind, next).map((x) => [x.metric, x.value]));
    const now = this.now();
    for (const r of rows) {
      await this.deps.repo.updateManualRecord(r.id, {
        value: values.get(r.metricType) ?? r.value,
        startTime: measuredAt,
        endTime: measuredAt,
        metadata: newMeta as unknown as Prisma.InputJsonValue,
        syncedAt: now,
      });
    }
    await this.deps.audit.log({ actorId: v.userId, action: 'HEALTH_RECORD_UPDATED', targetType: 'HealthRecord', targetId: entryId, metadata: { elderId: v.elderId, kind: meta.kind } });
    return this.entryView(entryId, await this.deps.repo.findManualEntry(v.elderId, entryId), v)!;
  }

  async deleteEntry(v: Viewer, entryId: string): Promise<void> {
    this.assertCanView(v);
    const rows = await this.requireEntry(v, entryId);
    const meta = rows.map(metaOf).find((m) => m !== null);
    await this.deps.repo.deleteManualEntry(v.elderId, entryId);
    await this.deps.audit.log({ actorId: v.userId, action: 'HEALTH_RECORD_DELETED', targetType: 'HealthRecord', targetId: entryId, metadata: { elderId: v.elderId, kind: meta?.kind ?? null } });
  }

  /** The hand-typed entry, if this viewer may change it. Device readings ("device:…") never are. */
  private async requireEntry(v: Viewer, entryId: string): Promise<HealthRecordRow[]> {
    if (entryId.startsWith('device:')) throw AppError.forbidden('Readings from a device cannot be changed here.');
    const rows = await this.deps.repo.findManualEntry(v.elderId, entryId);
    if (rows.length === 0) throw AppError.notFound('Health record not found');
    const meta = rows.map(metaOf).find((m) => m !== null) ?? null;
    if (!meta || !this.mayChange(v, meta)) throw AppError.forbidden('You can only change readings you entered.');
    return rows;
  }

  private checkTime(at: Date): Date {
    const now = this.now();
    if (Number.isNaN(at.getTime())) throw AppError.badRequest('Please give the time of the reading.');
    if (at.getTime() > now.getTime() + MAX_FUTURE_MS) throw AppError.badRequest('The time of the reading cannot be in the future.');
    if (at < addDays(now, -MAX_AGE_DAYS)) throw AppError.badRequest('Readings older than a year cannot be added.');
    return at;
  }
}

function cleanNote(note: string | null | undefined): string | null {
  const t = note?.trim();
  return t ? t.slice(0, 200) : null;
}

function inRange(value: number | undefined, [lo, hi]: readonly [number, number]): value is number {
  return value !== undefined && Number.isFinite(value) && value >= lo && value <= hi;
}

/** Plausibility only: catches typing mistakes such as 1200 for 120. */
function checkValues(kind: TrackerKind, v: { value?: number; systolic?: number; diastolic?: number }) {
  if (kind === 'BLOOD_PRESSURE') {
    if (!inRange(v.systolic, PLAUSIBLE.systolic)) throw AppError.badRequest('Please check the top (systolic) number. It should be between 50 and 260.');
    if (!inRange(v.diastolic, PLAUSIBLE.diastolic)) throw AppError.badRequest('Please check the bottom (diastolic) number. It should be between 30 and 160.');
    if (v.diastolic >= v.systolic) throw AppError.badRequest('The top (systolic) number should be higher than the bottom (diastolic) number.');
    return;
  }
  const range = PLAUSIBLE[kind];
  if (!inRange(v.value, range)) {
    const unit = HEALTH_METRICS[SINGLE_METRIC[kind] as keyof typeof HEALTH_METRICS].unit;
    throw AppError.badRequest(`Please check the value. It should be between ${range[0]} and ${range[1]} ${unit}.`);
  }
}

function metricValues(kind: TrackerKind, v: { value?: number; systolic?: number; diastolic?: number }): { metric: string; value: number }[] {
  if (kind === 'BLOOD_PRESSURE') {
    return [
      { metric: SYS, value: Math.round(v.systolic!) },
      { metric: DIA, value: Math.round(v.diastolic!) },
    ];
  }
  const decimals = kind === 'BODY_TEMPERATURE' ? 100 : 10;
  return [{ metric: SINGLE_METRIC[kind], value: Math.round(v.value! * decimals) / decimals }];
}

/** Systolic and diastolic rows of the same reading, matched by entry (manual) or by time and source. */
function bloodPressurePairs(rows: HealthRecordRow[]) {
  const key = (r: HealthRecordRow) => (r.platform === 'MANUAL' ? `m:${r.externalId}` : `d:${r.platform}:${r.startTime.toISOString()}:${r.sourceName ?? ''}`);
  const dias = new Map<string, HealthRecordRow>();
  for (const r of rows) if (r.metricType === DIA) dias.set(key(r), r);
  const out: { id: string; systolic: number; diastolic: number; measuredAt: Date; source: ReadingSource; sourceName: string | null }[] = [];
  for (const r of rows) {
    if (r.metricType !== SYS) continue;
    const d = dias.get(key(r));
    if (!d) continue;
    out.push({
      id: r.id,
      systolic: r.value,
      diastolic: d.value,
      measuredAt: r.endTime,
      source: r.platform === 'MANUAL' ? 'MANUAL' : r.origin === 'DEMO' ? 'DEMO' : 'DEVICE',
      sourceName: r.sourceName,
    });
  }
  return out.sort((a, b) => a.measuredAt.getTime() - b.measuredAt.getTime());
}

/** Whole years, by calendar date. */
export function ageOn(dob: Date, now: Date): number {
  const [y, m, d] = dayKey(now).split('-').map(Number) as [number, number, number];
  const by = dob.getUTCFullYear();
  const bm = dob.getUTCMonth() + 1;
  const bd = dob.getUTCDate();
  return y - by - (m < bm || (m === bm && d < bd) ? 1 : 0);
}
