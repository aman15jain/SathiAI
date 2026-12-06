-- Messages: attachments (photo, video, voice note, document), smart cards and offline message
-- notices. Purely additive: existing messages become kind TEXT; nothing existing changes.

-- CreateEnum
CREATE TYPE "MessageKind" AS ENUM ('TEXT', 'IMAGE', 'VIDEO', 'FILE', 'VOICE', 'CARD');

-- CreateEnum
CREATE TYPE "MessageCardType" AS ENUM ('MEDICATION_REMINDER', 'SAFETY_ALERT', 'HEALTH_UPDATE');

-- AlterEnum
ALTER TYPE "NotificationType" ADD VALUE 'NEW_MESSAGE';

-- AlterTable
ALTER TABLE "direct_messages" ADD COLUMN     "card_ref_id" TEXT,
ADD COLUMN     "card_type" "MessageCardType",
ADD COLUMN     "kind" "MessageKind" NOT NULL DEFAULT 'TEXT';

-- CreateTable
CREATE TABLE "message_attachments" (
    "id" UUID NOT NULL,
    "message_id" UUID NOT NULL,
    "mime_type" TEXT NOT NULL,
    "file_name" TEXT NOT NULL,
    "size_bytes" INTEGER NOT NULL,
    "duration_ms" INTEGER,
    "data" BYTEA NOT NULL,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "message_attachments_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "message_attachments_message_id_key" ON "message_attachments"("message_id");

-- AddForeignKey
ALTER TABLE "message_attachments" ADD CONSTRAINT "message_attachments_message_id_fkey" FOREIGN KEY ("message_id") REFERENCES "direct_messages"("id") ON DELETE CASCADE ON UPDATE CASCADE;

