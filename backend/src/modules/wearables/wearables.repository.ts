import { Prisma, type HealthDataOrigin, type PrismaClient, type WearablePlatform } from '@prisma/client';
import type {
  HealthRecordInput,
  HealthRecordRow,
  UpsertConnectionInput,
  WearableConnectionRecord,
  WearableSettingsRecord,
  WearablesRepository,
  WearableSyncStatus,
} from './wearables.types';

const BATCH = 1000;

function toData(r: HealthRecordInput): Prisma.HealthRecordCreateManyInput {
  const { replaceExisting: _replace, metadata, ...rest } = r;
  return { ...rest, metadata: metadata ?? Prisma.JsonNull };
}

export class PrismaWearablesRepository implements WearablesRepository {
  constructor(private readonly prisma: PrismaClient) {}

  listConnections(elderId: string): Promise<WearableConnectionRecord[]> {
    return this.prisma.wearableConnection.findMany({ where: { elderId }, orderBy: { createdAt: 'asc' } });
  }

  findConnection(elderId: string, platform: WearablePlatform): Promise<WearableConnectionRecord | null> {
    return this.prisma.wearableConnection.findUnique({ where: { elderId_platform: { elderId, platform } } });
  }

  upsertConnection(input: UpsertConnectionInput): Promise<WearableConnectionRecord> {
    return this.prisma.wearableConnection.upsert({
      where: { elderId_platform: { elderId: input.elderId, platform: input.platform } },
      create: { ...input, status: 'CONNECTED', sourceNames: [] },
      update: { grantedMetrics: input.grantedMetrics, consentGivenAt: input.consentGivenAt, status: 'CONNECTED', revokedAt: null },
    });
  }

  revokeConnection(elderId: string, platform: WearablePlatform, at: Date): Promise<WearableConnectionRecord> {
    return this.prisma.wearableConnection.update({
      where: { elderId_platform: { elderId, platform } },
      data: { status: 'REVOKED', revokedAt: at, grantedMetrics: [] },
    });
  }

  async recordSync(
    elderId: string,
    platform: WearablePlatform,
    result: { status: WearableSyncStatus; at: Date; error: string | null; recordCount: number; sourceNames?: string[] },
  ): Promise<WearableConnectionRecord> {
    const existing = await this.findConnection(elderId, platform);
    const sources = [...new Set([...(existing?.sourceNames ?? []), ...(result.sourceNames ?? [])])].slice(0, 20);
    return this.prisma.wearableConnection.update({
      where: { elderId_platform: { elderId, platform } },
      data: {
        lastSyncStatus: result.status,
        lastSyncError: result.error,
        // A failed attempt doesn't move the "last successful sync" time.
        ...(result.status === 'SUCCESS' ? { lastSyncAt: result.at, lastSyncRecordCount: result.recordCount } : {}),
        sourceNames: sources,
      },
    });
  }

  getSettings(elderId: string): Promise<WearableSettingsRecord | null> {
    return this.prisma.elderWearableSettings.findUnique({ where: { elderId } });
  }

  setSharing(elderId: string, shareWithCaregivers: boolean): Promise<WearableSettingsRecord> {
    return this.prisma.elderWearableSettings.upsert({ where: { elderId }, create: { elderId, shareWithCaregivers }, update: { shareWithCaregivers } });
  }

  async saveRecords(records: HealthRecordInput[]): Promise<{ inserted: number; updated: number; duplicates: number }> {
    let plainInserted = 0;
    let inserted = 0;
    let updated = 0;
    const plain = records.filter((r) => !r.replaceExisting);
    for (let i = 0; i < plain.length; i += BATCH) {
      const res = await this.prisma.healthRecord.createMany({ data: plain.slice(i, i + BATCH).map(toData), skipDuplicates: true });
      plainInserted += res.count;
    }
    inserted = plainInserted;
    for (const r of records.filter((x) => x.replaceExisting)) {
      const where = { elderId_origin_dedupeKey: { elderId: r.elderId, origin: r.origin, dedupeKey: r.dedupeKey } };
      const existed = await this.prisma.healthRecord.findUnique({ where, select: { id: true } });
      const data = toData(r);
      await this.prisma.healthRecord.upsert({ where, create: data as Prisma.HealthRecordUncheckedCreateInput, update: { value: r.value, endTime: r.endTime, syncedAt: r.syncedAt, sourceName: r.sourceName } });
      if (existed) updated++;
      else inserted++;
    }
    return { inserted, updated, duplicates: plain.length - plainInserted };
  }

  listRecords(elderId: string, origin: HealthDataOrigin, from: Date, to: Date, metricTypes?: string[], limit = 20_000): Promise<HealthRecordRow[]> {
    return this.prisma.healthRecord.findMany({
      where: { elderId, origin, startTime: { gte: from, lte: to }, ...(metricTypes?.length ? { metricType: { in: metricTypes } } : {}) },
      orderBy: { startTime: 'asc' },
      take: limit,
    });
  }

  listManualRecords(elderId: string, from: Date, to: Date, metricTypes?: string[]): Promise<HealthRecordRow[]> {
    return this.prisma.healthRecord.findMany({
      where: { elderId, origin: 'REAL', platform: 'MANUAL', startTime: { gte: from, lte: to }, ...(metricTypes?.length ? { metricType: { in: metricTypes } } : {}) },
      orderBy: { startTime: 'asc' },
      take: 20_000,
    });
  }

  findManualEntry(elderId: string, entryId: string): Promise<HealthRecordRow[]> {
    return this.prisma.healthRecord.findMany({ where: { elderId, origin: 'REAL', platform: 'MANUAL', externalId: entryId } });
  }

  updateManualRecord(id: string, data: { value: number; startTime: Date; endTime: Date; metadata: Prisma.InputJsonValue; syncedAt: Date }): Promise<HealthRecordRow> {
    return this.prisma.healthRecord.update({ where: { id }, data });
  }

  async deleteManualEntry(elderId: string, entryId: string): Promise<number> {
    const res = await this.prisma.healthRecord.deleteMany({ where: { elderId, origin: 'REAL', platform: 'MANUAL', externalId: entryId } });
    return res.count;
  }

  async deleteDemoRecords(elderId: string): Promise<number> {
    const res = await this.prisma.healthRecord.deleteMany({ where: { elderId, origin: 'DEMO' } });
    return res.count;
  }
}
