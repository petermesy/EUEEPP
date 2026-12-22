const test = require('node:test');
const assert = require('node:assert/strict');
const { createQuestionLibraryService } = require('../src/services/question-library.service');

test('returns published questions as a cursor-paginated offline page', async () => {
  let query;
  const service = createQuestionLibraryService({
    prisma: {
      examQuestion: {
        async findMany(input) {
          query = input;
          return [{
            id: '00000000-0000-4000-8000-000000000001',
            sourceFile: '2017/2017_physics_questions.jsonl',
            questionNumber: 8,
            year: 2017,
            subject: 'Physics',
            grade: null,
            topic: null,
            questionText: 'What is a vector?',
            choices: { A: 'Magnitude and direction' },
            passage: null,
            instructions: null,
            answerKey: 'A',
            answerKeyVerified: true,
            explanation: 'A verified explanation.',
            explanationVerified: true,
            sourcePage: 2,
            hasVisuals: true,
            reviewStatus: 'PUBLISHED',
            images: [{
              fileUrl: 'https://res.cloudinary.com/demo/image/upload/a.png',
              mimeType: 'image/png',
              label: null,
              choiceLabel: 'A',
              displayOrder: 1,
            }],
          }, {
            id: '00000000-0000-4000-8000-000000000002',
          }];
        },
      },
    },
  });

  const result = await service.listPage({
    cursor: '00000000-0000-4000-8000-000000000000',
    limit: 1,
  });

  assert.deepEqual(query.where, { reviewStatus: 'PUBLISHED' });
  assert.deepEqual(query.cursor, { id: '00000000-0000-4000-8000-000000000000' });
  assert.equal(query.take, 2);
  assert.equal(result.items.length, 1);
  assert.equal(result.items[0].answer, 'A');
  assert.equal(result.items[0].explanation, 'A verified explanation.');
  assert.equal(result.items[0].source.year, 2017);
  assert.equal(result.items[0].images[0].url, 'https://res.cloudinary.com/demo/image/upload/a.png');
  assert.equal(result.nextCursor, result.items[0].id);
});

test('does not expose unverified keys in the offline library', async () => {
  const service = createQuestionLibraryService({
    prisma: {
      examQuestion: {
        async findMany() {
          return [{
            id: '00000000-0000-4000-8000-000000000001',
            sourceFile: '2017/2017_physics_questions.jsonl',
            questionNumber: null,
            year: 2017,
            subject: 'Physics',
            grade: null,
            topic: null,
            questionText: 'Question',
            choices: {},
            passage: null,
            instructions: null,
            answerKey: 'A',
            answerKeyVerified: false,
            explanation: 'Explanation',
            explanationVerified: false,
            sourcePage: null,
            hasVisuals: false,
            reviewStatus: 'PUBLISHED',
            images: [],
          }];
        },
      },
    },
  });

  const result = await service.listPage();
  assert.equal(result.items[0].answer, null);
  assert.equal(result.items[0].explanation, null);
});

