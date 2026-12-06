import type { Prisma } from '@prisma/client';
import { resolveElderScope, type FamilyAccessCheck } from '../../common/access/elderScope';
import type { AuditLogger } from '../../common/audit/auditLog';
import { AppError } from '../../common/errors/AppError';
import type { AuthContext } from '../../common/middleware/authenticate';
import { addDays, dayKey } from '../../common/utils/dateRange';
import { logger } from '../../config/logger';
import { DEMO_DEVICE, DEMO_HISTORY_DAYS, DEMO_SOURCE, generateDemoRecords } from './demoData';
import { HEALTH_METRICS, HEALTH_METRIC_TYPES, isHealthMetricType, type HealthMetricType } from './healthMetrics';
import { computeHealthSummary, type HealthSummary } from './healthSummary';
import type { HealthDataOrigin, HealthRecordInput, WearableConnectionRecord, WearablePlatform, WearablesRepository } from './wearables.types';

export const DEMO_LABEL = 'DEMO DATA – NOT REAL HEALTH READINGS';

type SnapshotReading = { value: number; unit: string; measuredAt: string } | null;

export interface WearableSnapshot {
  available: boolean;
  origin: HealthDataOrigin;
  demoLabel: string | null;
  sharedWithCaregivers: boolean;
  lastSyncAt: string | null;
  latest: {
    heartRate: SnapshotReading;
    restingHeartRate: SnapshotReading;
    bloodOxygen: SnapshotReading;
    bloodPressureSystolic: SnapshotReading;
    bloodPressureDiastolic: SnapshotReading;
    bloodGlucose: SnapshotReading;
  };
  lastSleep: { totalMinutes: number; end: string } | null;
}
const MAX_FUTURE_SKEW_MS = 5 * 60_000;
const DEMO_TOP_UP_MS = 60 * 60_000;

/** One record as the app sends it after reading Health Connect / Apple Health. */
export interface IncomingHealthRecord {
  metricType: string;
  value: number;
  unit: string;
  startTime: Date;
  endTime: Date;
  sourceName?: string | null;
  sourceDevice?: string | null;
  externalId?: string | null;
  /** A daily total the platform aggregated (e.g. today's steps): replaces the stored total. */
  aggregate?: boolean;
  metadata?: Record<string, unknown> | null;
}

export interface WearablesDeps {
  repo: WearablesRepository;
  family: FamilyAccessCheck;
  audit: AuditLogger;
  /** WEARABLE_DEMO_MODE. Never true in production (refused at start-up). */
  demoMode: boolean;
  now?: () => Date;
}

function connectionView(c: WearableConnectionRecord) {
  return {
    platform: c.platform,
    status: c.status,
    grantedMetrics: c.grantedMetrics,
    consentGivenAt: c.consentGivenAt.toISOString(),
    revokedAt: c.revokedAt?.toISOString() ?? null,
    lastSyncAt: c.lastSyncAt?.toISOString() ?? null,
    lastSyncStatus: c.lastSyncStatus,
    lastSyncError: c.lastSyncError,
    lastSyncRecordCount: c.lastSyncRecordCount,
    sourceNames: c.sourceNames,
  };
}

/**
 * Wearable health data: consent/connection management, deduplicated incremental sync from the
 * device, summaries and history for the elder and (only when the elder chose to share) their
 * ACCEPTED-linked caregivers. Demo data is kept apart by origin: in demo mode only DEMO records
 * are read and the real sync endpoint is disabled; outside demo mode DEMO records are never read.
 */
export class WearablesService {
  private readonly now: () => Date;
  /** Demo loads in progress, so parallel requests for one elder share a single load. */
  private readonly demoLoads = new Map<string, Promise<unknown>>();

  constructor(private readonly deps: WearablesDeps) {
    this.now = deps.now ?? (() => new Date());
  }

  private get origin(): HealthDataOrigin {
    return this.deps.demoMode ? 'DEMO' : 'REAL';
  }

  /** Elder = own data. Caregiver = ACCEPTED link (resolveElderScope) AND the elder's consent to share. */
  async resolveViewer(auth: AuthContext, requestedElderId: string | undefined): Promise<string> {
    const elderId = await resolveElderScope(auth, requestedElderId, this.deps.family);
    if (auth.role === 'CAREGIVER') {
      const settings = await this.deps.repo.getSettings(elderId);
      if (!settings?.shareWithCaregivers) throw AppError.forbidden('This elder has not shared their wearable health data with caregivers.');
    }
    return elderId;
  }

  async status(elderId: string) {
    await this.ensureDemoData(elderId);
    const [connections, settings] = await Promise.all([this.deps.repo.listConnections(elderId), this.deps.repo.getSettings(elderId)]);
    const visible = connections.filter((c) => (this.deps.demoMode ? c.platform === 'DEMO' : c.platform !== 'DEMO'));
    return {
      demoMode: this.deps.demoMode,
      demoLabel: this.deps.demoMode ? DEMO_LABEL : null,
      connections: visible.map(connectionView),
      shareWithCaregivers: settings?.shareWithCaregivers ?? false,
      metrics: HEALTH_METRIC_TYPES.map((type) => ({ type, ...HEALTH_METRICS[type] })),
    };
  }

  async setSharing(elderId: string, share: boolean) {
    const settings = await this.deps.repo.setSharing(elderId, share);
    await this.deps.audit.log({ actorId: elderId, action: 'WEARABLE_SHARING_CHANGED', targetType: 'ElderWearableSettings', targetId: elderId, metadata: { share } });
    return { shareWithCaregivers: settings.shareWithCaregivers };
  }

  async connect(elderId: string, platform: WearablePlatform, grantedMetrics: string[]) {
    if (platform === 'DEMO') throw AppError.badRequest('Use the demo endpoints to connect the demo source.');
    if (this.deps.demoMode) throw AppError.conflict('Demo mode is on, so real wearable connections are disabled on this server.');
    const unknown = grantedMetrics.filter((m) => !isHealthMetricType(m));
    if (unknown.length) throw AppError.badRequest(`Unknown health metrics: ${unknown.join(', ')}`);
    const connection = await this.deps.repo.upsertConnection({ elderId, platform, grantedMetrics: [...new Set(grantedMetrics)], consentGivenAt: this.now() });
    await this.deps.audit.log({ actorId: elderId, action: 'WEARABLE_CONNECTED', targetType: 'WearableConnection', targetId: connection.id, metadata: { platform, metrics: grantedMetrics.length } });
    return connectionView(connection);
  }

  /** Stops syncing and forgets the granted permissions. Already-synced history is kept. */
  async disconnect(elderId: string, platform: WearablePlatform) {
    const existing = await this.deps.repo.findConnection(elderId, platform);
    if (!existing) throw AppError.notFound('No such wearable connection');
    const connection = await this.deps.repo.revokeConnection(elderId, platform, this.now());
    await this.deps.audit.log({ actorId: elderId, action: 'WEARABLE_DISCONNECTED', targetType: 'WearableConnection', targetId: connection.id, metadata: { platform } });
    return connectionView(connection);
  }

  async sync(elderId: string, platform: WearablePlatform, incoming: IncomingHealthRecord[]) {
    if (this.deps.demoMode) throw AppError.conflict('Demo mode is on: real health data is not accepted, so demo and real readings can never mix.');
    if (platform === 'DEMO') throw AppError.badRequest('Demo data cannot be uploaded.');
    const connection = await this.deps.repo.findConnection(elderId, platform);
    if (!connection || connection.status !== 'CONNECTED') throw AppError.conflict('Connect this health platform (and give permission) before syncing.');

    const now = this.now();
    const granted = new Set(connection.grantedMetrics);
    const rejected: { metricType: string; reason: string }[] = [];
    const accepted: HealthRecordInput[] = [];
    for (const r of incoming) {
      const reason = !isHealthMetricType(r.metricType)
        ? 'unknown metric'
        : !granted.has(r.metricType)
          ? 'permission not granted for this metric'
          : r.unit !== HEALTH_METRICS[r.metricType].unit
            ? `expected unit ${HEALTH_METRICS[r.metricType].unit}`
            : !Number.isFinite(r.value)
              ? 'invalid value'
              : r.endTime < r.startTime
                ? 'end before start'
                : r.startTime.getTime() > now.getTime() + MAX_FUTURE_SKEW_MS
                  ? 'measured in the future'
                  : null;
      if (reason) {
        rejected.push({ metricType: r.metricType, reason });
        continue;
      }
      const source = r.sourceName?.trim() || null;
      const dedupeKey = r.aggregate
        ? `${platform}:daily:${r.metricType}:${dayKey(r.startTime)}:${source ?? ''}`
        : r.externalId
          ? `${platform}:id:${r.externalId}`
          : `${platform}:${r.metricType}:${r.startTime.toISOString()}:${r.endTime.toISOString()}:${source ?? ''}:${r.value}`;
      accepted.push({
        elderId,
        origin: 'REAL',
        platform,
        metricType: r.metricType,
        value: r.value,
        unit: r.unit,
        startTime: r.startTime,
        endTime: r.endTime,
        sourceName: source,
        sourceDevice: r.sourceDevice?.trim() || null,
        externalId: r.externalId ?? null,
        dedupeKey,
        metadata: (r.metadata ?? null) as Prisma.InputJsonValue | null,
        syncedAt: now,
        replaceExisting: !!r.aggregate,
      });
    }

    const saved = await this.deps.repo.saveRecords(accepted);
    const sourceNames = [...new Set(accepted.map((a) => a.sourceName).filter((s): s is string => !!s))];
    const updatedConnection = await this.deps.repo.recordSync(elderId, platform, { status: 'SUCCESS', at: now, error: null, recordCount: saved.inserted + saved.updated, sourceNames });
    await this.deps.audit.log({ actorId: elderId, action: 'WEARABLE_SYNCED', targetType: 'WearableConnection', targetId: updatedConnection.id, metadata: { ...saved, rejected: rejected.length } });
    return { ...saved, rejected: rejected.length, rejectedSamples: rejected.slice(0, 20), syncedAt: now.toISOString(), connection: connectionView(updatedConnection) };
  }

  /** The app reports a failed device read/upload so the last-sync status is honest. */
  async reportSyncFailure(elderId: string, platform: WearablePlatform, error: string) {
    const connection = await this.deps.repo.findConnection(elderId, platform);
    if (!connection) throw AppError.notFound('No such wearable connection');
    const updated = await this.deps.repo.recordSync(elderId, platform, { status: 'FAILED', at: this.now(), error: error.slice(0, 300), recordCount: 0 });
    return connectionView(updated);
  }

  async summary(elderId: string, days: number): Promise<HealthSummary & { demoMode: boolean; demoLabel: string | null; connections: ReturnType<typeof connectionView>[]; lastSyncAt: string | null }> {
    await this.ensureDemoData(elderId);
    const now = this.now();
    // One extra day so last night's sleep (which starts the previous evening) is included.
    const records = await this.deps.repo.listRecords(elderId, this.origin, addDays(now, -days), now);
    const summary = computeHealthSummary(records, now, days);
    const { connections } = await this.status(elderId);
    const lastSyncAt = connections.map((c) => c.lastSyncAt).filter((x): x is string => !!x).sort().pop() ?? null;
    return { ...summary, demoMode: this.deps.demoMode, demoLabel: this.deps.demoMode ? DEMO_LABEL : null, connections, lastSyncAt };
  }

  /**
   * Compact recent readings for the medication assistant's context (the elder's own question) and,
   * only when the elder chose to share wearable data, for caregiver side-effect briefs. Demo readings
   * are always labelled as demo; nothing is estimated when a metric is missing.
   */
  async contextSnapshot(elderId: string): Promise<WearableSnapshot> {
    const [summary, settings] = await Promise.all([this.summary(elderId, 2), this.deps.repo.getSettings(elderId)]);
    const pick = (type: HealthMetricType) => {
      const r = summary.latest[type];
      return r ? { value: r.value, unit: r.unit, measuredAt: r.measuredAt } : null;
    };
    const latest = {
      heartRate: pick('HEART_RATE'),
      restingHeartRate: pick('RESTING_HEART_RATE'),
      bloodOxygen: pick('BLOOD_OXYGEN'),
      bloodPressureSystolic: pick('BLOOD_PRESSURE_SYSTOLIC'),
      bloodPressureDiastolic: pick('BLOOD_PRESSURE_DIASTOLIC'),
      bloodGlucose: pick('BLOOD_GLUCOSE'),
    };
    const lastSleep = summary.lastSleep ? { totalMinutes: summary.lastSleep.totalMinutes, end: summary.lastSleep.end } : null;
    const available = Object.values(latest).some((v) => v !== null) || lastSleep !== null;
    return {
      available,
      origin: this.origin,
      demoLabel: summary.demoLabel,
      sharedWithCaregivers: settings?.shareWithCaregivers ?? false,
      lastSyncAt: summary.lastSyncAt,
      latest,
      lastSleep,
    };
  }

  async history(elderId: string, metric: HealthMetricType, days: number) {
    await this.ensureDemoData(elderId);
    const now = this.now();
    const rows = await this.deps.repo.listRecords(elderId, this.origin, addDays(now, -(days - 1)), now, [metric]);
    return {
      metric,
      ...HEALTH_METRICS[metric],
      demoMode: this.deps.demoMode,
      records: rows
        .slice(-2000)
        .reverse()
        .map((r) => ({ value: r.value, unit: r.unit, startTime: r.startTime.toISOString(), endTime: r.endTime.toISOString(), source: r.sourceName, device: r.sourceDevice, syncedAt: r.syncedAt.toISOString() })),
    };
  }

  // ---- demo mode only ------------------------------------------------------------------------

  private assertDemo() {
    if (!this.deps.demoMode) throw AppError.notFound('Resource not found');
  }

  /**
   * Demo mode only: stores the synthetic watch data the first time an elder's health data is read,
   * and tops it up when it is over an hour old. An elder who disconnected the demo watch stays
   * disconnected. A failed load never breaks the screen.
   */
  async ensureDemoData(elderId: string): Promise<void> {
    if (!this.deps.demoMode) return;
    let load = this.demoLoads.get(elderId);
    if (!load) {
      const connection = await this.deps.repo.findConnection(elderId, 'DEMO');
      load = this.demoLoads.get(elderId);
      if (!load) {
        const now = this.now();
        const last = connection?.lastSyncAt ?? null;
        if (connection && connection.status !== 'CONNECTED') return;
        if (last && now.getTime() - last.getTime() < DEMO_TOP_UP_MS) return;
        load = (connection ? this.demoReload(elderId, false, true) : this.demoConnect(elderId))
          .catch((err) => logger.warn({ err }, 'demo wearable data could not be loaded'))
          .finally(() => this.demoLoads.delete(elderId));
        this.demoLoads.set(elderId, load);
        // Today's data is already there: show it now and refresh in the background.
        if (last && dayKey(last) === dayKey(now)) return;
      }
    }
    await load;
  }

  /** Demo "connect": no device or platform permission — synthetic records only, labelled as such. */
  async demoConnect(elderId: string) {
    this.assertDemo();
    await this.deps.repo.upsertConnection({ elderId, platform: 'DEMO', grantedMetrics: HEALTH_METRIC_TYPES, consentGivenAt: this.now() });
    return this.demoReload(elderId, false);
  }

  /**
   * Regenerates the deterministic demo history up to now. reset=true first clears DEMO rows;
   * topUp=true only generates the days since the last load.
   */
  async demoReload(elderId: string, reset: boolean, topUp = false) {
    this.assertDemo();
    const now = this.now();
    const connection = await this.deps.repo.findConnection(elderId, 'DEMO');
    if (!connection || connection.status !== 'CONNECTED') throw AppError.conflict('Connect the demo source first.');
    const removed = reset ? await this.deps.repo.deleteDemoRecords(elderId) : 0;
    const last = connection.lastSyncAt;
    const days = topUp && last ? Math.min(DEMO_HISTORY_DAYS, Math.ceil((now.getTime() - last.getTime()) / 86_400_000) + 1) : DEMO_HISTORY_DAYS;
    const records = generateDemoRecords(elderId, now, days).map<HealthRecordInput>((r) => ({
      elderId,
      origin: 'DEMO',
      platform: 'DEMO',
      metricType: r.metricType,
      value: r.value,
      unit: r.unit,
      startTime: r.startTime,
      endTime: r.endTime,
      sourceName: DEMO_SOURCE,
      sourceDevice: DEMO_DEVICE,
      externalId: null,
      dedupeKey: r.dedupeKey,
      metadata: r.metadata as Prisma.InputJsonValue,
      syncedAt: now,
      // A day's totals grow until the day is over, so only days from the last load on can change.
      replaceExisting: !!last && dayKey(r.startTime) >= dayKey(last) && ['STEPS', 'DISTANCE', 'WALKING_DURATION', 'ACTIVE_CALORIES', 'TOTAL_CALORIES', 'FLOORS_CLIMBED'].includes(r.metricType),
    }));
    const saved = await this.deps.repo.saveRecords(records);
    const updated = await this.deps.repo.recordSync(elderId, 'DEMO', { status: 'SUCCESS', at: now, error: null, recordCount: saved.inserted + saved.updated, sourceNames: [DEMO_SOURCE] });
    return { demoLabel: DEMO_LABEL, removed, ...saved, connection: connectionView(updated) };
  }
}
