ALTER TYPE "PaymentReceiptStatus" ADD VALUE 'VERIFYING';

ALTER TABLE "payment_receipts"
    ADD COLUMN "verificationBank" VARCHAR(20),
    ADD COLUMN "verificationTransactionHash" CHAR(64),
    ADD COLUMN "verifyEtRequestId" VARCHAR(64),
    ADD COLUMN "verificationAmountEtb" VARCHAR(32),
    ADD COLUMN "verificationCurrency" VARCHAR(8),
    ADD COLUMN "verificationMessage" VARCHAR(500);

CREATE UNIQUE INDEX "payment_receipts_verifyEtRequestId_key"
    ON "payment_receipts"("verifyEtRequestId");
CREATE UNIQUE INDEX "payment_receipts_verificationTransactionHash_key"
    ON "payment_receipts"("verificationTransactionHash");
