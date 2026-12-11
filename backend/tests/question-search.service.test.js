const test = require('node:test');
const assert = require('node:assert/strict');
const { createQuestionSearchService } = require('../src/services/question-search.service');

test('search returns citations and verified answers from published questions', async () => {
  let query;
  const service = createQuestionSearchService({
    prisma: {
      async $queryRaw(statement) {
        query = statement;
        return [{
          id: 'question-id',
          sourceFile: '2017/2017_physics_questions.jsonl',
          questionNumber: 8,
          year: 2017,
          subject: 'Physics',
          grade: null,
          topic: null,
          questionText: 'What is a vector?',
          choices: { A: 'Magnitude and direction' },
          sourcePage: 2,
          hasVisuals: false,
          reviewStatus: 'PUBLISHED',
          verifiedAnswer: 'A',
          verifiedExplanation: 'A verified explanation.',
          images: [{
            url: 'https://res.cloudinary.com/demo/image/upload/question.png',
            mimeType: 'image/png',
            label: null,
            choiceLabel: 'A',
            displayOrder: 1,
          }],
        }];
      },
    },
  });

  const result = await service.search({
    query: 'vector',
    subject: 'Physics',
    year: 2017,
  });

  assert.match(query.sql, /websearch_to_tsquery/);
  assert.match(query.sql, /"reviewStatus" = 'PUBLISHED'/);
  assert.equal(query.values.includes('Physics'), true);
  assert.equal(result.status, 'retrieved');
  assert.equal(result.generatedContent, false);
  assert.equal(result.items[0].reviewStatus, 'PUBLISHED');
  assert.equal(result.items[0].answer, 'A');
  assert.equal(result.items[0].explanation, 'A verified explanation.');
  assert.equal(result.items[0].source.year, 2017);
  assert.equal(result.items[0].source.file, '2017/2017_physics_questions.jsonl');
  assert.equal(result.items[0].images[0].mimeType, 'image/png');
});

test('rejects empty or overly long question-search queries', async () => {
  const service = createQuestionSearchService({
    prisma: { async $queryRaw() { throw new Error('must not query'); } },
  });

  await assert.rejects(service.search({ query: ' ' }), { status: 400 });
  await assert.rejects(service.search({ query: 'q'.repeat(301) }), { status: 400 });
});

test('excludes previously cited questions when searching for additional matches', async () => {
  let query;
  const service = createQuestionSearchService({
    prisma: {
      async $queryRaw(statement) {
        query = statement;
        return [];
      },
    },
  });

  await service.search({
    query: 'hydraulic press Pascal principle',
    excludeQuestionIds: [
      '00000000-0000-4000-8000-000000000001',
      'not-a-uuid',
    ],
  });

  assert.match(query.sql, /"id" NOT IN \(\?::uuid\)/);
  assert.ok(query.values.includes('00000000-0000-4000-8000-000000000001'));
  assert.equal(query.values.includes('not-a-uuid'), false);
});

test('lists published questions by subject and year without requiring keyword matches', async () => {
  let input;
  const service = createQuestionSearchService({
    prisma: {
      examQuestion: {
        async findMany(options) {
          input = options;
          return [{
            id: 'chemistry-2016-q1',
            sourceFile: '2016/chemistry.jsonl',
            questionNumber: 1,
            year: 2016,
            subject: 'Chemistry',
            grade: null,
            topic: null,
            questionText: 'Which statement describes a chemical change?',
            choices: { A: 'A new substance forms' },
            passage: null,
            instructions: null,
            sourcePage: 1,
            hasVisuals: false,
            reviewStatus: 'PUBLISHED',
            answerKey: 'A',
            answerKeyVerified: true,
            explanation: 'A chemical change forms a new substance.',
            explanationVerified: true,
          }];
        },
      },
    },
  });

  const result = await service.listPublished({
    subject: 'Chemistry',
    year: 2016,
    limit: 6,
  });

  assert.deepEqual(input.where, {
    reviewStatus: 'PUBLISHED',
    subject: { equals: 'Chemistry', mode: 'insensitive' },
    year: 2016,
  });
  assert.equal(input.take, 6);
  assert.equal(result.items[0].answer, 'A');
  assert.equal(result.items[0].source.subject, 'Chemistry');
  assert.equal(result.items[0].source.year, 2016);
});
