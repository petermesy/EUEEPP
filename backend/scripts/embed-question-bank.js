#!/usr/bin/env node
require('dotenv').config();

const { questionDocumentText } = require('../src/services/gemini.service');

const BATCH_SIZE = 25;
const BATCH_INTERVAL_MS = 18_000;
const MAX_RETRIES = 5;

function sleep(milliseconds) {
  return new Promise((resolve) => setTimeout(resolve, milliseconds));
}

function isTransientEmbeddingError(error) {
  return error.status === 503 ||
    error.message === 'Gemini could not be reached. Please try again.';
}

async function embedBatchWithRetry(gemini, questions) {
  for (let attempt = 0; ; attempt += 1) {
    try {
      return await gemini.embedDocuments(questions.map(questionDocumentText));
    } catch (error) {
      if (!isTransientEmbeddingError(error) || attempt >= MAX_RETRIES) {
        throw error;
      }
      const delay = Math.min(60_000, 20_000 * (2 ** attempt));
      process.stderr.write(
        `Gemini is rate-limited or temporarily unreachable; retrying in ${Math.round(delay / 1000)} seconds.\n`,
      );
      await sleep(delay);
    }
  }
}

async function main() {
  const apply = process.argv.includes('--apply');
  if (apply && !process.env.GEMINI_API_KEY) {
    throw new Error('Set GEMINI_API_KEY in backend/.env before generating embeddings.');
  }
  const { PrismaClient } = require('@prisma/client');
  const { createGeminiService } = require('../src/services/gemini.service');
  const prisma = new PrismaClient();
  try {
    await prisma.$connect();
    const questions = await prisma.examQuestion.findMany({
      where: { reviewStatus: 'PUBLISHED' },
      orderBy: { id: 'asc' },
      select: {
        id: true,
        sourceFile: true,
        sourceQuestionId: true,
        questionText: true,
        passage: true,
        instructions: true,
        choices: true,
        year: true,
        subject: true,
        embedding: true,
      },
    });
    const pending = questions.filter((question) => !isEmbedding(question.embedding));
    process.stdout.write(`${JSON.stringify({
      publishedQuestions: questions.length,
      alreadyEmbedded: questions.length - pending.length,
      pendingEmbeddings: pending.length,
      batchSize: BATCH_SIZE,
      mode: apply ? 'apply' : 'dry-run',
    }, null, 2)}\n`);
    if (!apply) {
      process.stdout.write('Dry run only. Re-run with --apply to generate Gemini embeddings.\n');
      return;
    }

    const gemini = createGeminiService({
      apiKey: process.env.GEMINI_API_KEY,
      embeddingModel: process.env.GEMINI_EMBEDDING_MODEL || 'gemini-embedding-001',
      generationModel: process.env.GEMINI_GENERATION_MODEL || 'gemini-2.5-flash',
    });
    let embedded = 0;
    for (let start = 0; start < pending.length; start += BATCH_SIZE) {
      const batch = pending.slice(start, start + BATCH_SIZE);
      const vectors = await embedBatchWithRetry(gemini, batch);
      await prisma.$transaction(batch.map((question, index) =>
        prisma.examQuestion.update({
          where: { id: question.id },
          data: { embedding: vectors[index] },
        }),
      ));
      embedded += batch.length;
      process.stdout.write(`Generated embeddings for ${embedded}/${pending.length} questions.\n`);
      if (start + BATCH_SIZE < pending.length) {
        await sleep(BATCH_INTERVAL_MS);
      }
    }
  } finally {
    await prisma.$disconnect();
  }
}

function isEmbedding(value) {
  return Array.isArray(value) &&
    value.length === 768 &&
    value.every((number) => Number.isFinite(number));
}

main().catch((error) => {
  process.stderr.write(`Question embedding failed: ${error.message}\n`);
  process.exitCode = 1;
});
