-- Phase 15: Edit Profile (optional phone on profiles) + Find Care (the family's own care providers).
-- Purely additive: one new enum, new enum values, two nullable columns and one new table.

-- CreateEnum
CREATE TYPE "CareServiceType" AS ENUM ('NURSING', 'ELDER_CARE', 'PHYSIOTHERAPY', 'COMPANION', 'OTHER');

-- AlterEnum
-- This migration adds more than one value to an enum.
-- With PostgreSQL versions 11 and earlier, this is not possible
-- in a single migration. This can be worked around by creating
-- multiple migrations, each migration adding only one value to
-- the enum.


ALTER TYPE "AuditAction" ADD VALUE 'PROFILE_UPDATED';
ALTER TYPE "AuditAction" ADD VALUE 'CARE_PROVIDER_ADDED';
ALTER TYPE "AuditAction" ADD VALUE 'CARE_PROVIDER_UPDATED';
ALTER TYPE "AuditAction" ADD VALUE 'CARE_PROVIDER_REMOVED';

-- AlterTable
ALTER TABLE "caregiver_profiles" ADD COLUMN     "phone" TEXT;

-- AlterTable
ALTER TABLE "elder_profiles" ADD COLUMN     "phone" TEXT;

-- CreateTable
CREATE TABLE "care_providers" (
    "id" UUID NOT NULL,
    "elder_id" UUID NOT NULL,
    "added_by_id" UUID,
    "service_type" "CareServiceType" NOT NULL,
    "name" TEXT NOT NULL,
    "phone" TEXT NOT NULL,
    "organization" TEXT,
    "visit_schedule" TEXT,
    "notes" TEXT,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "care_providers_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "care_providers_elder_id_service_type_idx" ON "care_providers"("elder_id", "service_type");

-- AddForeignKey
ALTER TABLE "care_providers" ADD CONSTRAINT "care_providers_elder_id_fkey" FOREIGN KEY ("elder_id") REFERENCES "users"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "care_providers" ADD CONSTRAINT "care_providers_added_by_id_fkey" FOREIGN KEY ("added_by_id") REFERENCES "users"("id") ON DELETE SET NULL ON UPDATE CASCADE;

