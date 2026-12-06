-- Find Caregivers: professional listings, weekly availability, bookings, reviews and favourites.
-- Purely additive: new enums/values and new tables; no existing table or row is changed.

-- CreateEnum
CREATE TYPE "CareBookingStatus" AS ENUM ('CONFIRMED', 'CANCELLED', 'COMPLETED');

-- CreateEnum
CREATE TYPE "CarePaymentStatus" AS ENUM ('UNPAID', 'PAID');

-- AlterEnum
ALTER TYPE "Role" ADD VALUE 'PROFESSIONAL';

-- AlterEnum
-- This migration adds more than one value to an enum.
-- With PostgreSQL versions 11 and earlier, this is not possible
-- in a single migration. This can be worked around by creating
-- multiple migrations, each migration adding only one value to
-- the enum.


ALTER TYPE "AuditAction" ADD VALUE 'PROFESSIONAL_PROFILE_UPDATED';
ALTER TYPE "AuditAction" ADD VALUE 'PROFESSIONAL_VERIFICATION_CHANGED';
ALTER TYPE "AuditAction" ADD VALUE 'CARE_BOOKING_CREATED';
ALTER TYPE "AuditAction" ADD VALUE 'CARE_BOOKING_UPDATED';
ALTER TYPE "AuditAction" ADD VALUE 'CARE_BOOKING_RESCHEDULED';
ALTER TYPE "AuditAction" ADD VALUE 'CARE_BOOKING_CANCELLED';
ALTER TYPE "AuditAction" ADD VALUE 'CARE_BOOKING_COMPLETED';
ALTER TYPE "AuditAction" ADD VALUE 'CARE_BOOKING_PAID';
ALTER TYPE "AuditAction" ADD VALUE 'CARE_REVIEW_ADDED';

-- AlterEnum
ALTER TYPE "NotificationType" ADD VALUE 'CARE_BOOKING';

-- CreateTable
CREATE TABLE "professional_profiles" (
    "id" UUID NOT NULL,
    "user_id" UUID NOT NULL,
    "full_name" TEXT NOT NULL,
    "phone" TEXT,
    "headline" TEXT,
    "about" TEXT,
    "primary_service" "CareServiceType" NOT NULL DEFAULT 'ELDER_CARE',
    "service_types" "CareServiceType"[],
    "skills" TEXT[],
    "city" TEXT,
    "hourly_rate_paise" INTEGER,
    "years_experience" INTEGER,
    "is_listed" BOOLEAN NOT NULL DEFAULT false,
    "verified_at" TIMESTAMP(3),
    "verified_by_id" UUID,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "professional_profiles_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "professional_services" (
    "id" UUID NOT NULL,
    "professional_id" UUID NOT NULL,
    "title" TEXT NOT NULL,
    "description" TEXT,
    "sort_order" INTEGER NOT NULL DEFAULT 0,

    CONSTRAINT "professional_services_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "professional_availability" (
    "id" UUID NOT NULL,
    "professional_id" UUID NOT NULL,
    "weekday" INTEGER NOT NULL,
    "start_minute" INTEGER NOT NULL,

    CONSTRAINT "professional_availability_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "care_bookings" (
    "id" UUID NOT NULL,
    "professional_id" UUID NOT NULL,
    "elder_id" UUID NOT NULL,
    "booked_by_id" UUID,
    "service_id" UUID,
    "service_title" TEXT NOT NULL,
    "service_description" TEXT,
    "start_at" TIMESTAMP(3) NOT NULL,
    "end_at" TIMESTAMP(3) NOT NULL,
    "address" TEXT NOT NULL,
    "notes" TEXT,
    "hourly_rate_paise" INTEGER NOT NULL,
    "total_paise" INTEGER NOT NULL,
    "payment_method" TEXT NOT NULL DEFAULT 'DIRECT',
    "payment_status" "CarePaymentStatus" NOT NULL DEFAULT 'UNPAID',
    "paid_at" TIMESTAMP(3),
    "status" "CareBookingStatus" NOT NULL DEFAULT 'CONFIRMED',
    "cancelled_at" TIMESTAMP(3),
    "cancelled_by_id" UUID,
    "cancel_reason" TEXT,
    "completed_at" TIMESTAMP(3),
    "reminder_sent_at" TIMESTAMP(3),
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "care_bookings_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "care_reviews" (
    "id" UUID NOT NULL,
    "booking_id" UUID NOT NULL,
    "professional_id" UUID NOT NULL,
    "author_id" UUID,
    "rating" INTEGER NOT NULL,
    "comment" TEXT,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "care_reviews_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "favorite_professionals" (
    "user_id" UUID NOT NULL,
    "professional_id" UUID NOT NULL,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "favorite_professionals_pkey" PRIMARY KEY ("user_id","professional_id")
);

-- CreateIndex
CREATE UNIQUE INDEX "professional_profiles_user_id_key" ON "professional_profiles"("user_id");

-- CreateIndex
CREATE INDEX "professional_profiles_is_listed_verified_at_idx" ON "professional_profiles"("is_listed", "verified_at");

-- CreateIndex
CREATE INDEX "professional_services_professional_id_idx" ON "professional_services"("professional_id");

-- CreateIndex
CREATE UNIQUE INDEX "professional_availability_professional_id_weekday_start_min_key" ON "professional_availability"("professional_id", "weekday", "start_minute");

-- CreateIndex
CREATE INDEX "care_bookings_professional_id_start_at_idx" ON "care_bookings"("professional_id", "start_at");

-- CreateIndex
CREATE INDEX "care_bookings_elder_id_start_at_idx" ON "care_bookings"("elder_id", "start_at");

-- CreateIndex
CREATE INDEX "care_bookings_status_start_at_idx" ON "care_bookings"("status", "start_at");

-- CreateIndex
CREATE UNIQUE INDEX "care_reviews_booking_id_key" ON "care_reviews"("booking_id");

-- CreateIndex
CREATE INDEX "care_reviews_professional_id_created_at_idx" ON "care_reviews"("professional_id", "created_at");

-- AddForeignKey
ALTER TABLE "professional_profiles" ADD CONSTRAINT "professional_profiles_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "users"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "professional_profiles" ADD CONSTRAINT "professional_profiles_verified_by_id_fkey" FOREIGN KEY ("verified_by_id") REFERENCES "users"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "professional_services" ADD CONSTRAINT "professional_services_professional_id_fkey" FOREIGN KEY ("professional_id") REFERENCES "professional_profiles"("user_id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "professional_availability" ADD CONSTRAINT "professional_availability_professional_id_fkey" FOREIGN KEY ("professional_id") REFERENCES "professional_profiles"("user_id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "care_bookings" ADD CONSTRAINT "care_bookings_professional_id_fkey" FOREIGN KEY ("professional_id") REFERENCES "users"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "care_bookings" ADD CONSTRAINT "care_bookings_elder_id_fkey" FOREIGN KEY ("elder_id") REFERENCES "users"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "care_bookings" ADD CONSTRAINT "care_bookings_booked_by_id_fkey" FOREIGN KEY ("booked_by_id") REFERENCES "users"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "care_bookings" ADD CONSTRAINT "care_bookings_service_id_fkey" FOREIGN KEY ("service_id") REFERENCES "professional_services"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "care_bookings" ADD CONSTRAINT "care_bookings_cancelled_by_id_fkey" FOREIGN KEY ("cancelled_by_id") REFERENCES "users"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "care_reviews" ADD CONSTRAINT "care_reviews_booking_id_fkey" FOREIGN KEY ("booking_id") REFERENCES "care_bookings"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "care_reviews" ADD CONSTRAINT "care_reviews_professional_id_fkey" FOREIGN KEY ("professional_id") REFERENCES "users"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "care_reviews" ADD CONSTRAINT "care_reviews_author_id_fkey" FOREIGN KEY ("author_id") REFERENCES "users"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "favorite_professionals" ADD CONSTRAINT "favorite_professionals_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "users"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "favorite_professionals" ADD CONSTRAINT "favorite_professionals_professional_id_fkey" FOREIGN KEY ("professional_id") REFERENCES "users"("id") ON DELETE CASCADE ON UPDATE CASCADE;


-- One active (not cancelled) booking per professional and start time. Prisma can't express a
-- partial unique index, so it lives here; the API turns a violation into a 409 "slot taken".
CREATE UNIQUE INDEX "care_bookings_active_slot_key" ON "care_bookings"("professional_id", "start_at") WHERE "status" <> 'CANCELLED';

-- Ratings are whole stars, 1 to 5; slots are whole minutes inside a day.
ALTER TABLE "care_reviews" ADD CONSTRAINT "care_reviews_rating_check" CHECK ("rating" BETWEEN 1 AND 5);
ALTER TABLE "professional_availability" ADD CONSTRAINT "professional_availability_slot_check" CHECK ("weekday" BETWEEN 0 AND 6 AND "start_minute" BETWEEN 0 AND 1380);
