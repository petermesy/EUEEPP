ALTER TYPE "UserStatus" ADD VALUE 'PENDING_PAYMENT';

CREATE TYPE "PaymentReceiptStatus" AS ENUM (
    'AWAITING_RECEIPT',
    'PENDING_REVIEW',
    'APPROVED',
    'REJECTED',
    'CANCELLED'
);

CREATE TABLE "app_settings" (
    "key" VARCHAR(100) NOT NULL,
    "value" VARCHAR(500) NOT NULL,
    "updatedAt" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "app_settings_pkey" PRIMARY KEY ("key")
);

CREATE TABLE "payment_receipts" (
    "id" UUID NOT NULL,
    "userId" UUID NOT NULL,
    "referenceHash" CHAR(64) NOT NULL,
    "status" "PaymentReceiptStatus" NOT NULL DEFAULT 'AWAITING_RECEIPT',
    "telegramUserId" VARCHAR(32),
    "telegramFileId" VARCHAR(512),
    "telegramFileUniqueId" VARCHAR(256),
    "telegramFileType" VARCHAR(32),
    "originalFileName" VARCHAR(255),
    "submittedAt" TIMESTAMP(3),
    "reviewedAt" TIMESTAMP(3),
    "reviewedByTelegramId" VARCHAR(32),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "payment_receipts_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "payment_receipts_referenceHash_key"
    ON "payment_receipts"("referenceHash");
CREATE INDEX "payment_receipts_status_createdAt_idx"
    ON "payment_receipts"("status", "createdAt");
CREATE INDEX "payment_receipts_userId_createdAt_idx"
    ON "payment_receipts"("userId", "createdAt");

ALTER TABLE "payment_receipts"
    ADD CONSTRAINT "payment_receipts_userId_fkey"
    FOREIGN KEY ("userId") REFERENCES "users"("id")
    ON DELETE CASCADE ON UPDATE CASCADE;
