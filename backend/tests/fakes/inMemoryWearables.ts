import { randomUUID } from 'node:crypto';
import type { HealthDataOrigin, Prisma, WearablePlatform } from '@prisma/client';
import type {
  HealthRecordInput,
  HealthRecordRow,
  UpsertConnectionInput,
  WearableConnectionRecord,
  WearableSettingsRecord,
  WearablesRepository,
  WearableSyncStatus,
} from '../../src/modules/wearables/wearables.types';

/** Mirrors the Prisma repository, including the (elderId, origin, dedupeKey) uniqueness. */
export class InMemoryWearablesRepository implements WearablesRepository {
  readonly connections = new Map<string, WearableConnectionRecord>();
  readonly settings = new Map<string, WearableSettingsRecord>();
  readonly records = new Map<string, HealthRecordRow>();

  private ckey(elderId: string, platform: string) {
    return `${elderId}:${platform}`;
  }

  async listConnections(elderId: string) {
    return [...this.connections.values()].filter((c) => c.elderId === elderId);
  }

  async findConnection(elderId: string, platform: WearablePlatform) {
    return this.connections.get(this.ckey(elderId, platform)) ?? null;
  }

  async upsertConnection(input: UpsertConnectionInput) {
    const now = new Date();
    const existing = this.connections.get(this.ckey(input.elderId, input.platform));
    const c: WearableConnectionRecord = existing
      ? { ...existing, grantedMetrics: input.grantedMetrics, consentGivenAt: input.consentGivenAt, status: 'CONNECTED', revokedAt: null, updatedAt: now }
      : {
          id: randomUUID(),
          ...input,
          status: 'CONNECTED',
          revokedAt: null,
          lastSyncAt: null,
          lastSyncStatus: 'NEVER',
          lastSyncError: null,
          lastSyncRecordCount: 0,
          sourceNames: [],
          createdAt: now,
          updatedAt: now,
        };
    this.connections.set(this.ckey(input.elderId, input.platform), c);
    return c;
  }

  async revokeConnection(elderId: string, platform: WearablePlatform, at: Date) {
    const c = this.connections.get(this.ckey(elderId, platform))!;
    Object.assign(c, { status: 'REVOKED', revokedAt: at, grantedMetrics: [] });
    return c;
  }

  async recordSync(elderId: string, platform: WearablePlatform, r: { status: WearableSyncStatus; at: Date; error: string | null; recordCount: number; sourceNames?: string[] }) {
    const c = this.connections.get(this.ckey(elderId, platform))!;
    c.lastSyncStatus = r.status;
    c.lastSyncError = r.error;
    if (r.status === 'SUCCESS') {
      c.lastSyncAt = r.at;
      c.lastSyncRecordCount = r.recordCount;
    }
    c.sourceNames = [...new Set([...c.sourceNames, ...(r.sourceNames ?? [])])];
    return c;
  }

  async getSettings(elderId: string) {
    return this.settings.get(elderId) ?? null;
  }

  async setSharing(elderId: string, shareWithCaregivers: boolean) {
    const now = new Date();
    const s: WearableSettingsRecord = { id: this.settings.get(elderId)?.id ?? randomUUID(), elderId, shareWithCaregivers, createdAt: now, updatedAt: now };
    this.settings.set(elderId, s);
    return s;
  }

  async saveRecords(records: HealthRecordInput[]) {
    let inserted = 0;
    let updated = 0;
    let duplicates = 0;
    for (const r of records) {
      const key = `${r.elderId}:${r.origin}:${r.dedupeKey}`;
      const existing = this.records.get(key);
      if (existing) {
        if (r.replaceExisting) {
          Object.assign(existing, { value: r.value, endTime: r.endTime, syncedAt: r.syncedAt, sourceName: r.sourceName });
          updated++;
        } else duplicates++;
        continue;
      }
      const { replaceExisting: _r, metadata, ...rest } = r;
      this.records.set(key, { id: randomUUID(), ...rest, metadata: (metadata ?? null) as Prisma.JsonValue, createdAt: r.syncedAt, updatedAt: r.syncedAt });
      inserted++;
    }
    return { inserted, updated, duplicates };
  }

  async listRecords(elderId: string, origin: HealthDataOrigin, from: Date, to: Date, metricTypes?: string[], limit = 20_000) {
    return [...this.records.values()]
      .filter((r) => r.elderId === elderId && r.origin === origin && r.startTime >= from && r.startTime <= to && (!metricTypes?.length || metricTypes.includes(r.metricType)))
      .sort((a, b) => a.startTime.getTime() - b.startTime.getTime())
      .slice(0, limit);
  }

  async listManualRecords(elderId: string, from: Date, to: Date, metricTypes?: string[]) {
    return [...this.records.values()]
      .filter((r) => r.elderId === elderId && r.origin === 'REAL' && r.platform === 'MANUAL' && r.startTime >= from && r.startTime <= to && (!metricTypes?.length || metricTypes.includes(r.metricType)))
      .sort((a, b) => a.startTime.getTime() - b.startTime.getTime());
  }

  async findManualEntry(elderId: string, entryId: string) {
    return [...this.records.values()].filter((r) => r.elderId === elderId && r.origin === 'REAL' && r.platform === 'MANUAL' && r.externalId === entryId);
  }

  async updateManualRecord(id: string, data: { value: number; startTime: Date; endTime: Date; metadata: Prisma.InputJsonValue; syncedAt: Date }) {
    const r = [...this.records.values()].find((x) => x.id === id);
    if (!r) throw new Error('record not found');
    Object.assign(r, { ...data, metadata: data.metadata as Prisma.JsonValue, updatedAt: data.syncedAt });
    return r;
  }

  async deleteManualEntry(elderId: string, entryId: string) {
    let n = 0;
    for (const [k, r] of this.records) {
      if (r.elderId === elderId && r.origin === 'REAL' && r.platform === 'MANUAL' && r.externalId === entryId) {
        this.records.delete(k);
        n++;
      }
    }
    return n;
  }

  async deleteDemoRecords(elderId: string) {
    let n = 0;
    for (const [k, r] of this.records) {
      if (r.elderId === elderId && r.origin === 'DEMO') {
        this.records.delete(k);
        n++;
      }
    }
    return n;
  }
}
