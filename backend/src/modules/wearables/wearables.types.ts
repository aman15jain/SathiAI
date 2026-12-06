import type {
  ElderWearableSettings,
  HealthDataOrigin,
  HealthRecord,
  Prisma,
  WearableConnection,
  WearablePlatform,
  WearableSyncStatus,
} from '@prisma/client';

export type WearableConnectionRecord = WearableConnection;
export type HealthRecordRow = HealthRecord;
export type WearableSettingsRecord = ElderWearableSettings;
export type { HealthDataOrigin, WearablePlatform, WearableSyncStatus };

export interface HealthRecordInput {
  elderId: string;
  origin: HealthDataOrigin;
  platform: WearablePlatform;
  metricType: string;
  value: number;
  unit: string;
  startTime: Date;
  endTime: Date;
  sourceName: string | null;
  sourceDevice: string | null;
  externalId: string | null;
  dedupeKey: string;
  metadata: Prisma.InputJsonValue | null;
  syncedAt: Date;
  /** Daily totals (e.g. today's steps) grow during the day: update in place instead of skipping. */
  replaceExisting: boolean;
}

export interface UpsertConnectionInput {
  elderId: string;
  platform: WearablePlatform;
  grantedMetrics: string[];
  consentGivenAt: Date;
}

export interface WearablesRepository {
  listConnections(elderId: string): Promise<WearableConnectionRecord[]>;
  findConnection(elderId: string, platform: WearablePlatform): Promise<WearableConnectionRecord | null>;
  upsertConnection(input: UpsertConnectionInput): Promise<WearableConnectionRecord>;
  revokeConnection(elderId: string, platform: WearablePlatform, at: Date): Promise<WearableConnectionRecord>;
  recordSync(
    elderId: string,
    platform: WearablePlatform,
    result: { status: WearableSyncStatus; at: Date; error: string | null; recordCount: number; sourceNames?: string[] },
  ): Promise<WearableConnectionRecord>;

  getSettings(elderId: string): Promise<WearableSettingsRecord | null>;
  setSharing(elderId: string, shareWithCaregivers: boolean): Promise<WearableSettingsRecord>;

  /** Inserts new records; existing dedupe keys are skipped (or updated when replaceExisting). */
  saveRecords(records: HealthRecordInput[]): Promise<{ inserted: number; updated: number; duplicates: number }>;
  listRecords(elderId: string, origin: HealthDataOrigin, from: Date, to: Date, metricTypes?: string[], limit?: number): Promise<HealthRecordRow[]>;
  /** Demo reset only: removes this elder's synthetic DEMO records (never REAL ones). */
  deleteDemoRecords(elderId: string): Promise<number>;

  // Health Tracker: readings typed in by hand (platform MANUAL, origin REAL). One entry is one or
  // two rows (blood pressure is a systolic and a diastolic row) sharing externalId = the entry id.
  listManualRecords(elderId: string, from: Date, to: Date, metricTypes?: string[]): Promise<HealthRecordRow[]>;
  findManualEntry(elderId: string, entryId: string): Promise<HealthRecordRow[]>;
  updateManualRecord(id: string, data: { value: number; startTime: Date; endTime: Date; metadata: Prisma.InputJsonValue; syncedAt: Date }): Promise<HealthRecordRow>;
  /** Removes one manual entry (never device data). Returns the number of rows removed. */
  deleteManualEntry(elderId: string, entryId: string): Promise<number>;
}
