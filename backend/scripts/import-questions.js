#!/usr/bin/env node
require('dotenv').config();

const path = require('node:path');
const { parseQuestionFiles } = require('../src/services/question-import');
const { importQuestionRecords } = require('../src/services/question-import-runner');

async function main() {
  const apply = process.argv.includes('--apply');
  const refreshImages = process.argv.includes('--refresh-images');
  const subjectArgument = process.argv.find((argument) =>
    argument.startsWith('--subject='),
  );
  const subjectFilter = subjectArgument
    ? subjectArgument.slice('--subject='.length).trim().toLowerCase()
    : null;
  if (subjectArgument && !subjectFilter) {
    throw new Error('--subject requires a subject name.');
  }
  const sourceDirectory = path.resolve(
    process.argv.find((argument) => argument.startsWith('--source='))
      ?.slice('--source='.length) || path.join(__dirname, '../../RAG/jsonl_questions'),
  );
  const { questions, report } = await parseQuestionFiles(sourceDirectory);
  const selectedQuestions = subjectFilter
    ? questions.filter((question) => question.subject.toLowerCase() === subjectFilter)
    : questions;
  if (subjectFilter && selectedQuestions.length === 0) {
    throw new Error(`No questions found for subject "${subjectFilter}".`);
  }
  process.stdout.write(`${JSON.stringify({
    sourceDirectory,
    ...report,
    selection: {
      subject: subjectFilter,
      questions: selectedQuestions.length,
      imageAssets: selectedQuestions.reduce(
        (total, question) => total + question.images.length,
        0,
      ),
      refreshImages,
    },
    mode: apply ? 'apply' : 'dry-run',
  }, null, 2)}\n`);

  if (!apply) {
    process.stdout.write('Dry run only. Re-run with --apply to import reviewed records.\n');
    return;
  }

  const { PrismaClient } = require('@prisma/client');
  const { createCloudinaryUploader } = require('../src/services/cloudinary.service');
  const prisma = new PrismaClient();
  try {
    await prisma.$connect();
    const result = await importQuestionRecords({
      prisma,
      cloudinaryUploader: createCloudinaryUploader({
        cloudName: process.env.CLOUDINARY_CLOUD_NAME,
        apiKey: process.env.CLOUDINARY_API_KEY,
        apiSecret: process.env.CLOUDINARY_API_SECRET,
        folder: process.env.CLOUDINARY_CONTENT_FOLDER || 'euee-prep/questions',
      }),
      questions: selectedQuestions,
      forceImageRefresh: () => refreshImages,
      onProgress(result) {
        if (result.processed % 50 === 0) {
          process.stdout.write(
            `Processed ${result.processed} questions (${result.inserted} new, ${result.updatedExisting} updated) and uploaded ${result.uploadedImages} images...\n`,
          );
        }
      },
    });
    process.stdout.write(`${JSON.stringify(result, null, 2)}\n`);
  } finally {
    await prisma.$disconnect();
  }
}

main().catch((error) => {
  process.stderr.write(`Question import failed: ${error.message}\n`);
  process.exitCode = 1;
});
