ALTER TABLE "study_materials"
    ALTER COLUMN "uploadedByTelegramId" DROP NOT NULL,
    ADD COLUMN "uploadedByUserId" UUID;

CREATE INDEX "study_materials_uploadedByUserId_idx"
    ON "study_materials"("uploadedByUserId");

ALTER TABLE "study_materials"
    ADD CONSTRAINT "study_materials_uploadedByUserId_fkey"
    FOREIGN KEY ("uploadedByUserId")
    REFERENCES "users"("id")
    ON DELETE SET NULL
    ON UPDATE CASCADE;
