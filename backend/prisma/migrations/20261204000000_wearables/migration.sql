-- Phase 14: wearable health data (Health Connect / Apple Health) + demo-mode separation.
-- Purely additive: new enums/enum values and three new tables. Nothing existing is changed or dropped.

-- CreateEnum
CREATE TYPE "WearablePlatform" AS ENUM ('HEALTH_CONNECT', 'APPLE_HEALTH', 'DEMO');

-- CreateEnum
CREATE TYPE "WearableConnectionStatus" AS ENUM ('CONNECTED', 'REVOKED');

-- CreateEnum
CREATE TYPE "WearableSyncStatus" AS ENUM ('NEVER', 'SUCCESS', 'FAILED');

-- CreateEnum
CREATE TYPE "HealthDataOrigin" AS ENUM ('REAL', 'DEMO');

-- AlterEnum
-- This migration adds more than one value to an enum.
-- With PostgreSQL versions 11 and earlier, this is not possible
-- in a single migration. This can be worked around by creating
-- multiple migrations, each migration adding only one value to
-- the enum.


ALTER TYPE "AuditAction" ADD VALUE 'WEARABLE_CONNECTED';
ALTER TYPE "AuditAction" ADD VALUE 'WEARABLE_DISCONNECTED';
ALTER TYPE "AuditAction" ADD VALUE 'WEARABLE_SHARING_CHANGED';
ALTER TYPE "AuditAction" ADD VALUE 'WEARABLE_SYNCED';

-- AlterEnum
ALTER TYPE "VoiceIntentType" ADD VALUE 'HEALTH_STATUS';

-- CreateTable
CREATE TABLE "wearable_connections" (
    "id" UUID NOT NULL,
    "elder_id" UUID NOT NULL,
    "platform" "WearablePlatform" NOT NULL,
    "status" "WearableConnectionStatus" NOT NULL DEFAULT 'CONNECTED',
    "granted_metrics" TEXT[],
    "consent_given_at" TIMESTAMP(3) NOT NULL,
    "revoked_at" TIMESTAMP(3),
    "last_sync_at" TIMESTAMP(3),
    "last_sync_status" "WearableSyncStatus" NOT NULL DEFAULT 'NEVER',
    "last_sync_error" TEXT,
    "last_sync_record_count" INTEGER NOT NULL DEFAULT 0,
    "source_names" TEXT[],
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "wearable_connections_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "elder_wearable_settings" (
    "id" UUID NOT NULL,
    "elder_id" UUID NOT NULL,
    "share_with_caregivers" BOOLEAN NOT NULL DEFAULT false,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "elder_wearable_settings_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "health_records" (
    "id" UUID NOT NULL,
    "elder_id" UUID NOT NULL,
    "origin" "HealthDataOrigin" NOT NULL,
    "platform" "WearablePlatform" NOT NULL,
    "metric_type" TEXT NOT NULL,
    "value" DOUBLE PRECISION NOT NULL,
    "unit" TEXT NOT NULL,
    "start_time" TIMESTAMP(3) NOT NULL,
    "end_time" TIMESTAMP(3) NOT NULL,
    "source_name" TEXT,
    "source_device" TEXT,
    "external_id" TEXT,
    "dedupe_key" TEXT NOT NULL,
    "metadata" JSONB,
    "synced_at" TIMESTAMP(3) NOT NULL,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "health_records_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "wearable_connections_elder_id_platform_key" ON "wearable_connections"("elder_id", "platform");

-- CreateIndex
CREATE UNIQUE INDEX "elder_wearable_settings_elder_id_key" ON "elder_wearable_settings"("elder_id");

-- CreateIndex
CREATE INDEX "health_records_elder_id_origin_metric_type_start_time_idx" ON "health_records"("elder_id", "origin", "metric_type", "start_time");

-- CreateIndex
CREATE UNIQUE INDEX "health_records_elder_id_origin_dedupe_key_key" ON "health_records"("elder_id", "origin", "dedupe_key");

-- AddForeignKey
ALTER TABLE "wearable_connections" ADD CONSTRAINT "wearable_connections_elder_id_fkey" FOREIGN KEY ("elder_id") REFERENCES "users"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "elder_wearable_settings" ADD CONSTRAINT "elder_wearable_settings_elder_id_fkey" FOREIGN KEY ("elder_id") REFERENCES "users"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "health_records" ADD CONSTRAINT "health_records_elder_id_fkey" FOREIGN KEY ("elder_id") REFERENCES "users"("id") ON DELETE CASCADE ON UPDATE CASCADE;

