-- Phase 13: medication safety monitoring + structured medicine composition/prescriptions.
-- Purely additive: new enums/enum values, four nullable columns on "medicines", and new tables.
-- No existing column is changed or dropped, so it is safe to apply to a database with data.

-- CreateEnum
CREATE TYPE "MedicationConcernType" AS ENUM ('POSSIBLE_OVERDOSE', 'EXCESS_CONFIRMED_DOSES', 'DUPLICATE_INGREDIENT', 'DOSE_FREQUENCY_MISMATCH', 'PRESCRIPTION_MISMATCH', 'POSSIBLE_INTERACTION', 'ALLERGY_MATCH', 'HEALTH_CONDITION_CAUTION', 'MISSING_CLINICAL_INFO', 'REPEATED_MISSED_DOSES', 'SIDE_EFFECT_REPORTED', 'EMERGENCY_SYMPTOMS_REPORTED');

-- CreateEnum
CREATE TYPE "ConcernSeverity" AS ENUM ('INFO', 'WARNING', 'URGENT');

-- CreateEnum
CREATE TYPE "ConcernStatus" AS ENUM ('OPEN', 'ACKNOWLEDGED', 'RESOLVED');

-- CreateEnum
CREATE TYPE "ConcernOrigin" AS ENUM ('CONFIGURATION', 'EVENT');

-- CreateEnum
CREATE TYPE "SafetyCheckTrigger" AS ENUM ('MEDICINE_ADDED', 'MEDICINE_UPDATED', 'MEDICINE_REMOVED', 'SCHEDULE_CHANGED', 'PRESCRIPTION_CHANGED', 'HEALTH_PROFILE_CHANGED', 'DOSE_TAKEN', 'DOSE_SKIPPED', 'DOSE_MISSED', 'SIDE_EFFECT_REPORTED', 'PERIODIC_REVIEW', 'MANUAL_REVIEW');

-- CreateEnum
CREATE TYPE "SafetyCheckStatus" AS ENUM ('URGENT', 'CONCERNS_FOUND', 'INCOMPLETE', 'NO_ISSUES_DETECTED');

-- CreateEnum
CREATE TYPE "OrganFunction" AS ENUM ('UNKNOWN', 'NORMAL', 'IMPAIRED');

-- CreateEnum
CREATE TYPE "ReportChannel" AS ENUM ('VOICE', 'TEXT');

-- AlterEnum
-- This migration adds more than one value to an enum.
-- With PostgreSQL versions 11 and earlier, this is not possible
-- in a single migration. This can be worked around by creating
-- multiple migrations, each migration adding only one value to
-- the enum.


ALTER TYPE "AuditAction" ADD VALUE 'PRESCRIPTION_UPDATED';
ALTER TYPE "AuditAction" ADD VALUE 'HEALTH_PROFILE_UPDATED';
ALTER TYPE "AuditAction" ADD VALUE 'ALLERGY_ADDED';
ALTER TYPE "AuditAction" ADD VALUE 'ALLERGY_REMOVED';
ALTER TYPE "AuditAction" ADD VALUE 'SIDE_EFFECT_REPORTED';
ALTER TYPE "AuditAction" ADD VALUE 'MEDICATION_CONCERN_ACKNOWLEDGED';
ALTER TYPE "AuditAction" ADD VALUE 'MEDICATION_CONCERN_RESOLVED';

-- AlterEnum
ALTER TYPE "NotificationType" ADD VALUE 'MEDICATION_SAFETY';

-- AlterEnum
ALTER TYPE "VoiceIntentType" ADD VALUE 'SIDE_EFFECT_REPORT';

-- AlterTable
ALTER TABLE "medicines" ADD COLUMN     "brand_name" TEXT,
ADD COLUMN     "dose_unit" TEXT,
ADD COLUMN     "generic_name" TEXT,
ADD COLUMN     "units_per_dose" DOUBLE PRECISION;

-- CreateTable
CREATE TABLE "medicine_ingredients" (
    "id" UUID NOT NULL,
    "medicine_id" UUID NOT NULL,
    "name" TEXT NOT NULL,
    "normalized_name" TEXT NOT NULL,
    "strength_amount" DOUBLE PRECISION,
    "strength_unit" TEXT,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "medicine_ingredients_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "medicine_prescriptions" (
    "id" UUID NOT NULL,
    "medicine_id" UUID NOT NULL,
    "elder_id" UUID NOT NULL,
    "prescribed_name" TEXT,
    "prescribed_strength_amount" DOUBLE PRECISION,
    "prescribed_strength_unit" TEXT,
    "units_per_dose" DOUBLE PRECISION,
    "times_per_day" INTEGER,
    "max_units_per_day" DOUBLE PRECISION,
    "prescriber_name" TEXT,
    "prescribed_on" DATE,
    "notes" TEXT,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "medicine_prescriptions_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "elder_health_profiles" (
    "id" UUID NOT NULL,
    "elder_id" UUID NOT NULL,
    "date_of_birth" DATE,
    "kidney_function" "OrganFunction" NOT NULL DEFAULT 'UNKNOWN',
    "liver_function" "OrganFunction" NOT NULL DEFAULT 'UNKNOWN',
    "no_known_allergies" BOOLEAN NOT NULL DEFAULT false,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "elder_health_profiles_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "elder_allergies" (
    "id" UUID NOT NULL,
    "elder_id" UUID NOT NULL,
    "substance" TEXT NOT NULL,
    "normalized_substance" TEXT NOT NULL,
    "reaction" TEXT,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "elder_allergies_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "medication_concerns" (
    "id" UUID NOT NULL,
    "elder_id" UUID NOT NULL,
    "medicine_id" UUID,
    "type" "MedicationConcernType" NOT NULL,
    "severity" "ConcernSeverity" NOT NULL,
    "status" "ConcernStatus" NOT NULL DEFAULT 'OPEN',
    "origin" "ConcernOrigin" NOT NULL,
    "fingerprint" TEXT NOT NULL,
    "title" TEXT NOT NULL,
    "detail" TEXT NOT NULL,
    "evidence" JSONB,
    "first_detected_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "last_detected_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "acknowledged_at" TIMESTAMP(3),
    "acknowledged_by" UUID,
    "resolved_at" TIMESTAMP(3),
    "resolved_by" UUID,
    "resolution_note" TEXT,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "medication_concerns_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "medication_safety_checks" (
    "id" UUID NOT NULL,
    "elder_id" UUID NOT NULL,
    "trigger" "SafetyCheckTrigger" NOT NULL,
    "status" "SafetyCheckStatus" NOT NULL,
    "concern_count" INTEGER NOT NULL,
    "coverage" JSONB NOT NULL,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "medication_safety_checks_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "side_effect_reports" (
    "id" UUID NOT NULL,
    "elder_id" UUID NOT NULL,
    "description" TEXT NOT NULL,
    "channel" "ReportChannel" NOT NULL,
    "matched_symptoms" TEXT[],
    "is_emergency" BOOLEAN NOT NULL,
    "associations" JSONB,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "side_effect_reports_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "medicine_ingredients_medicine_id_idx" ON "medicine_ingredients"("medicine_id");

-- CreateIndex
CREATE INDEX "medicine_ingredients_normalized_name_idx" ON "medicine_ingredients"("normalized_name");

-- CreateIndex
CREATE UNIQUE INDEX "medicine_prescriptions_medicine_id_key" ON "medicine_prescriptions"("medicine_id");

-- CreateIndex
CREATE INDEX "medicine_prescriptions_elder_id_idx" ON "medicine_prescriptions"("elder_id");

-- CreateIndex
CREATE UNIQUE INDEX "elder_health_profiles_elder_id_key" ON "elder_health_profiles"("elder_id");

-- CreateIndex
CREATE INDEX "elder_allergies_elder_id_idx" ON "elder_allergies"("elder_id");

-- CreateIndex
CREATE INDEX "medication_concerns_elder_id_status_idx" ON "medication_concerns"("elder_id", "status");

-- CreateIndex
CREATE INDEX "medication_concerns_elder_id_fingerprint_idx" ON "medication_concerns"("elder_id", "fingerprint");

-- CreateIndex
CREATE INDEX "medication_safety_checks_elder_id_created_at_idx" ON "medication_safety_checks"("elder_id", "created_at");

-- CreateIndex
CREATE INDEX "side_effect_reports_elder_id_created_at_idx" ON "side_effect_reports"("elder_id", "created_at");

-- AddForeignKey
ALTER TABLE "medicine_ingredients" ADD CONSTRAINT "medicine_ingredients_medicine_id_fkey" FOREIGN KEY ("medicine_id") REFERENCES "medicines"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "medicine_prescriptions" ADD CONSTRAINT "medicine_prescriptions_medicine_id_fkey" FOREIGN KEY ("medicine_id") REFERENCES "medicines"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "medicine_prescriptions" ADD CONSTRAINT "medicine_prescriptions_elder_id_fkey" FOREIGN KEY ("elder_id") REFERENCES "users"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "elder_health_profiles" ADD CONSTRAINT "elder_health_profiles_elder_id_fkey" FOREIGN KEY ("elder_id") REFERENCES "users"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "elder_allergies" ADD CONSTRAINT "elder_allergies_elder_id_fkey" FOREIGN KEY ("elder_id") REFERENCES "users"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "medication_concerns" ADD CONSTRAINT "medication_concerns_elder_id_fkey" FOREIGN KEY ("elder_id") REFERENCES "users"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "medication_concerns" ADD CONSTRAINT "medication_concerns_acknowledged_by_fkey" FOREIGN KEY ("acknowledged_by") REFERENCES "users"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "medication_concerns" ADD CONSTRAINT "medication_concerns_resolved_by_fkey" FOREIGN KEY ("resolved_by") REFERENCES "users"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "medication_safety_checks" ADD CONSTRAINT "medication_safety_checks_elder_id_fkey" FOREIGN KEY ("elder_id") REFERENCES "users"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "side_effect_reports" ADD CONSTRAINT "side_effect_reports_elder_id_fkey" FOREIGN KEY ("elder_id") REFERENCES "users"("id") ON DELETE CASCADE ON UPDATE CASCADE;

