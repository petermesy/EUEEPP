CREATE TABLE "guest_usage" (
    "id" UUID NOT NULL,
    "identityHash" CHAR(64) NOT NULL,
    "usageDate" DATE NOT NULL,
    "aiQuestions" INTEGER NOT NULL DEFAULT 0,
    "sampleExercises" INTEGER NOT NULL DEFAULT 0,
    "updatedAt" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "guest_usage_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "guest_usage_identityHash_usageDate_key"
    ON "guest_usage"("identityHash", "usageDate");
CREATE INDEX "guest_usage_usageDate_idx" ON "guest_usage"("usageDate");

ALTER TABLE "users"
    ADD COLUMN "hasPaidAccess" BOOLEAN NOT NULL DEFAULT false;
UPDATE "users"
    SET "hasPaidAccess" = true
    WHERE "status" = 'ACTIVE';
