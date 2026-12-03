ALTER TYPE "UserStatus" ADD VALUE 'PENDING_ADMIN_APPROVAL';

CREATE TYPE "StudyMaterialType" AS ENUM ('TEXTBOOK', 'QUESTION_PAPER');

CREATE TABLE "study_materials" (
    "id" UUID NOT NULL,
    "title" VARCHAR(200) NOT NULL,
    "type" "StudyMaterialType" NOT NULL,
    "subject" VARCHAR(100) NOT NULL,
    "grade" VARCHAR(40) NOT NULL,
    "examYear" INTEGER,
    "cloudinaryPublicId" VARCHAR(255) NOT NULL,
    "fileUrl" VARCHAR(2048) NOT NULL,
    "originalFileName" VARCHAR(255) NOT NULL,
    "fileSizeBytes" INTEGER NOT NULL,
    "uploadedByTelegramId" VARCHAR(32) NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "study_materials_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "study_materials_cloudinaryPublicId_key"
    ON "study_materials"("cloudinaryPublicId");
CREATE INDEX "study_materials_type_subject_grade_idx"
    ON "study_materials"("type", "subject", "grade");
CREATE INDEX "study_materials_createdAt_idx"
    ON "study_materials"("createdAt");
