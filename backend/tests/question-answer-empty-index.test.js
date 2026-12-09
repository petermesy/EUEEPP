const test = require('node:test');
const assert = require('node:assert/strict');
const { createQuestionAnswerService } = require('../src/services/question-answer.service');

test('uses keyword retrieval while the semantic index is empty, then refreshes it', async () => {
  const vector = Array(768).fill(0);
  vector[0] = 1;
  const question = {
    id: 'question-1',
    year: 2018,
    subject: 'Physics',
    sourceFile: 'physics-2018.jsonl',
    questionNumber: 1,
    questionText: 'What is a vector?',
    choices: { A: 'A quantity with magnitude and direction' },
    passage: null,
    instructions: null,
    answerKey: null,
    answerKeyVerified: false,
    explanation: null,
    explanationVerified: false,
    sourcePage: 1,
  };
  let embeddingsReady = false;
  const service = createQuestionAnswerService({
    prisma: {
      examQuestion: {
        async findMany({ select }) {
          if (select.embedding) {
            return [{
              id: question.id,
              year: question.year,
              subject: question.subject,
              embedding: embeddingsReady ? vector : null,
            }];
          }
          return [question];
        },
      },
    },
    geminiService: {
      async embedQuery() {
        return vector;
      },
      async generateAnswer() {
        return 'A vector has magnitude and direction. [S1]';
      },
    },
    questionSearchService: {
      async search() {
        return { items: [{ id: question.id }] };
      },
    },
  });

  const keywordResult = await service.answer({ query: 'Explain vectors' });
  assert.equal(keywordResult.status, 'answered');
  assert.equal(keywordResult.retrievalMode, 'keyword');

  embeddingsReady = true;
  const semanticResult = await service.answer({ query: 'Explain vectors' });
  assert.equal(semanticResult.status, 'answered');
  assert.equal(semanticResult.retrievalMode, 'hybrid');
  assert.equal(semanticResult.citations[0].questionId, question.id);
});

test('uses keyword retrieval and the alternate LLM when Gemini query embedding is rate-limited', async () => {
  const question = {
    id: 'question-2',
    year: 2018,
    subject: 'Physics',
    sourceFile: 'physics-2018.jsonl',
    questionNumber: 2,
    questionText: 'How is acceleration related to force?',
    choices: { A: 'Newton second law' },
    passage: null,
    instructions: null,
    answerKey: null,
    answerKeyVerified: false,
    explanation: null,
    explanationVerified: false,
    sourcePage: 2,
  };
  let answerGenerationCalls = 0;
  const service = createQuestionAnswerService({
    prisma: {
      examQuestion: {
        async findMany({ select }) {
          return select.embedding ? [] : [question];
        },
      },
    },
    geminiService: {
      async embedQuery() {
        const error = new Error('Gemini is rate limited');
        error.status = 503;
        throw error;
      },
    },
    llmService: {
      async generateAnswer({ question: userQuestion, context }) {
        answerGenerationCalls += 1;
        assert.equal(userQuestion, 'How does force relate to acceleration?');
        assert.match(context, /Newton second law/);
        return 'Newton’s second law relates force and acceleration. [S1]';
      },
    },
    questionSearchService: {
      async search() {
        return { items: [{ id: question.id }] };
      },
    },
  });

  const result = await service.answer({
    query: 'How does force relate to acceleration?',
  });

  assert.equal(result.status, 'answered');
  assert.equal(result.retrievalMode, 'keyword');
  assert.equal(result.citations[0].questionId, question.id);
  assert.equal(answerGenerationCalls, 1);
});
