CREATE TYPE "QuestionReviewStatus" AS ENUM ('NEEDS_REVIEW', 'PUBLISHED', 'ARCHIVED');

CREATE TABLE "exam_questions" (
    "id" UUID NOT NULL,
    "sourceFile" VARCHAR(500) NOT NULL,
    "sourceQuestionId" VARCHAR(64) NOT NULL,
    "questionNumber" INTEGER,
    "year" INTEGER NOT NULL,
    "subject" VARCHAR(100) NOT NULL,
    "grade" VARCHAR(40),
    "topic" VARCHAR(120),
    "questionText" TEXT NOT NULL,
    "choices" JSONB NOT NULL,
    "passage" TEXT,
    "instructions" TEXT,
    "answerKey" VARCHAR(200),
    "answerKeyVerified" BOOLEAN NOT NULL DEFAULT false,
    "explanation" TEXT,
    "explanationVerified" BOOLEAN NOT NULL DEFAULT false,
    "sourcePage" INTEGER,
    "hasVisuals" BOOLEAN NOT NULL DEFAULT false,
    "reviewStatus" "QuestionReviewStatus" NOT NULL DEFAULT 'NEEDS_REVIEW',
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "exam_questions_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "exam_questions_sourceFile_sourceQuestionId_key"
    ON "exam_questions"("sourceFile", "sourceQuestionId");
CREATE INDEX "exam_questions_reviewStatus_year_subject_idx"
    ON "exam_questions"("reviewStatus", "year", "subject");
CREATE INDEX "exam_questions_search_vector_idx"
    ON "exam_questions"
    USING GIN (to_tsvector(
      'simple',
      coalesce("questionText", '') || ' ' ||
      coalesce("passage", '') || ' ' ||
      coalesce("instructions", '') || ' ' ||
      "choices"::text
    ));

CREATE TABLE "exam_question_images" (
    "id" UUID NOT NULL,
    "examQuestionId" UUID NOT NULL,
    "label" VARCHAR(160),
    "choiceLabel" VARCHAR(4),
    "displayOrder" INTEGER NOT NULL,
    "mimeType" VARCHAR(80) NOT NULL,
    "cloudinaryPublicId" VARCHAR(255) NOT NULL,
    "fileUrl" VARCHAR(2048) NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "exam_question_images_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "exam_question_images_examQuestionId_fkey"
      FOREIGN KEY ("examQuestionId") REFERENCES "exam_questions"("id")
      ON DELETE CASCADE ON UPDATE CASCADE
);

CREATE UNIQUE INDEX "exam_question_images_cloudinaryPublicId_key"
    ON "exam_question_images"("cloudinaryPublicId");
CREATE INDEX "exam_question_images_examQuestionId_displayOrder_idx"
    ON "exam_question_images"("examQuestionId", "displayOrder");
