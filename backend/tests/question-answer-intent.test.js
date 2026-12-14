const test = require('node:test');
const assert = require('node:assert/strict');
const { createQuestionAnswerService } = require('../src/services/question-answer.service');

const question = {
  id: '00000000-0000-4000-8000-000000000001',
  sourceFile: '2016/chemistry.jsonl',
  questionNumber: 1,
  year: 2016,
  subject: 'Chemistry',
  questionText: 'Which statement describes a chemical change?',
  choices: {
    A: 'A new substance forms',
    B: 'Matter disappears',
    C: 'It is only a change in shape',
    D: 'It changes state but forms a new substance',
  },
  passage: null,
  instructions: null,
  answerKey: 'A',
  answerKeyVerified: true,
  explanation: 'A chemical change forms a new substance.',
  explanationVerified: true,
  sourcePage: 1,
};

function makeService({
  generatedAnswer = 'Question 1. Which statement describes a chemical change? [S1]',
  questions = [question],
  searchItems = questions.map((item) => ({ id: item.id })),
} = {}) {
  const calls = {
    list: [],
    search: [],
    embeds: 0,
    embeddingQueries: [],
    questionLookups: [],
  };
  const service = createQuestionAnswerService({
    prisma: {
      examQuestion: {
        async findMany(input) {
          calls.questionLookups.push(input);
          const { select } = input;
          if (select.embedding) return [];
          const where = input.where;
          return questions.filter((item) =>
            (!where.id?.in || where.id.in.includes(item.id)) &&
            (!where.subject ||
              item.subject.toLowerCase() === where.subject.equals.toLowerCase()) &&
            (where.year == null || item.year === where.year) &&
            (where.questionNumber == null ||
              item.questionNumber === where.questionNumber),
          );
        },
      },
    },
    geminiService: {
      async embedQuery(query) {
        calls.embeds += 1;
        calls.embeddingQueries.push(query);
        return Array(768).fill(0);
      },
    },
    llmService: {
      async generateAnswer({ question: prompt, context, history, answerMode }) {
        calls.prompt = prompt;
        calls.context = context;
        calls.history = history;
        calls.answerMode = answerMode;
        return generatedAnswer;
      },
    },
    questionSearchService: {
      async listPublished(filters) {
        calls.list.push(filters);
        return { items: [{ id: question.id }] };
      },
      async search(filters) {
        calls.search.push(filters);
        return { items: searchItems };
      },
    },
  });
  return { service, calls };
}

test('responds to a greeting with study guidance without searching the question bank', async () => {
  const { service, calls } = makeService();

  const result = await service.answer({ query: 'hi' });

  assert.equal(result.status, 'answered');
  assert.match(result.answer, /^Hello!/);
  assert.match(result.answer, /ask me about a topic/i);
  assert.equal(result.generatedContent, false);
  assert.deepEqual(result.citations, []);
  assert.equal(calls.embeds, 0);
  assert.deepEqual(calls.search, []);
  assert.deepEqual(calls.questionLookups, []);
});

test('interprets a subject/year question request as filters and lists matching questions', async () => {
  const { service, calls } = makeService();

  const result = await service.answer({
    query: 'Bring me 2016 chemistry questions',
  });

  assert.deepEqual(calls.list, [{ subject: 'Chemistry', year: 2016, limit: 10 }]);
  assert.equal(calls.embeds, 0);
  assert.equal(result.status, 'answered');
  assert.equal(result.citations[0].source.subject, 'Chemistry');
  assert.equal(result.citations[0].source.year, 2016);
  assert.match(calls.context, /A new substance forms/);
});

test('normalizes the common attitude typo to Aptitude', async () => {
  const { service, calls } = makeService();

  await service.answer({ query: 'Bring me attitude questions' });

  assert.deepEqual(calls.list, [{ subject: 'Aptitude', year: null, limit: 10 }]);
});

test('suppresses unrelated citations when the answer model reports no relevant sources', async () => {
  const { service } = makeService({ generatedAnswer: 'NO_RELEVANT_SOURCES' });

  const result = await service.answer({
    query: 'Bring me questions related to enzymes',
  });

  assert.equal(result.status, 'no_results');
  assert.deepEqual(result.citations, []);
  assert.equal(result.generatedContent, false);
});

test('answers textbook explanations from general knowledge when the question bank has no match', async () => {
  const { service, calls } = makeService({
    searchItems: [],
    generatedAnswer: 'Photosynthesis is how plants use light to make food.',
  });
  const query =
    'Explain this passage in simple language for a Grade 9 student: Photosynthesis converts light into chemical energy.';

  const result = await service.answer({ query });

  assert.equal(result.status, 'answered');
  assert.equal(result.answer, 'Photosynthesis is how plants use light to make food.');
  assert.equal(result.generatedContent, true);
  assert.deepEqual(result.citations, []);
  assert.equal(result.retrievalMode, 'general');
  assert.equal(calls.answerMode, 'general');
  assert.equal(calls.context, '');
  assert.equal(calls.prompt, query);
});

test('keeps explicit question-bank browsing grounded when there are no matches', async () => {
  const { service, calls } = makeService({ searchItems: [] });

  const result = await service.answer({
    query: 'Show me 2016 chemistry questions about enzymes',
  });

  assert.equal(result.status, 'no_results');
  assert.equal(calls.answerMode, undefined);
  assert.deepEqual(result.citations, []);
});

test('uses the previous answer citations to resolve conversational follow-ups', async () => {
  const { service, calls } = makeService();
  const history = [
    { role: 'user', content: 'Show me 2016 chemistry questions.', citations: [] },
    {
      role: 'assistant',
      content: 'Here is the question about chemical changes. [S1]',
      citations: [{ questionId: question.id }],
    },
  ];

  const result = await service.answer({
    query: 'Explain the answer of the above question.',
    history,
  });

  assert.equal(calls.embeds, 0);
  assert.deepEqual(calls.search, []);
  const citedQuestionLookup = calls.questionLookups.find((lookup) =>
    lookup.where.id?.in,
  );
  assert.deepEqual(citedQuestionLookup.where, {
    id: { in: [question.id] },
    reviewStatus: 'PUBLISHED',
  });
  assert.match(calls.context, /Verified answer key: A/);
  assert.deepEqual(calls.history, history);
  assert.equal(result.status, 'answered');
  assert.equal(result.retrievalMode, 'conversation');
  assert.equal(result.citations[0].questionId, question.id);
});

test('resolves a plain answer request from the previous question without a verified key', async () => {
  const unverifiedQuestion = {
    ...question,
    answerKey: null,
    answerKeyVerified: false,
    explanation: null,
    explanationVerified: false,
  };
  const { service, calls } = makeService({
    questions: [unverifiedQuestion],
    searchItems: [],
    generatedAnswer: 'Based on the choices, A is the best answer, but this is not an official key. [S1]',
  });
  const history = [
    { role: 'user', content: 'Explain this Biology question.', citations: [] },
    {
      role: 'assistant',
      content: 'I cannot confirm an official answer. [S1]',
      citations: [{
        sourceId: 'S1',
        questionId: unverifiedQuestion.id,
        questionText: unverifiedQuestion.questionText,
        source: { subject: 'Biology', year: 2018 },
      }],
    },
  ];

  const result = await service.answer({ query: 'What is the answer?', history });

  assert.equal(calls.embeds, 0);
  assert.deepEqual(calls.search, []);
  assert.deepEqual(calls.questionLookups[0].where, {
    id: { in: [unverifiedQuestion.id] },
    reviewStatus: 'PUBLISHED',
  });
  assert.doesNotMatch(calls.context, /Verified answer key/);
  assert.match(calls.prompt, /What is the answer\?/);
  assert.equal(result.status, 'answered');
  assert.equal(result.retrievalMode, 'conversation');
  assert.equal(result.citations[0].questionId, unverifiedQuestion.id);
});

test('resolves a choice-letter follow-up from the previous cited question', async () => {
  const { service, calls } = makeService();
  const history = [
    { role: 'user', content: 'Explain this chemistry question.', citations: [] },
    {
      role: 'assistant',
      content: 'The answer is A because a new substance forms. [S1]',
      citations: [{ questionId: question.id }],
    },
  ];

  let result;
  for (const query of ['What about D?', 'What choice D?']) {
    result = await service.answer({ query, history });
  }

  assert.equal(calls.embeds, 0);
  assert.deepEqual(calls.search, []);
  assert.equal(calls.questionLookups.length, 4);
  for (const lookup of calls.questionLookups) {
    assert.deepEqual(lookup.where, {
      id: { in: [question.id] },
      reviewStatus: 'PUBLISHED',
    });
  }
  assert.match(calls.context, /D\. It changes state but forms a new substance/);
  assert.match(calls.context, /Verified answer key: A/);
  assert.equal(result.status, 'answered');
  assert.equal(result.retrievalMode, 'conversation');
  assert.equal(result.citations[0].questionId, question.id);
});

test('matches a pasted question to an older citation instead of the latest source list', async () => {
  const { service, calls } = makeService();
  const unrelatedQuestionId = '00000000-0000-4000-8000-000000000002';
  const history = [
    { role: 'user', content: 'Why is the answer D?', citations: [] },
    {
      role: 'assistant',
      content: 'Here is the Chemistry question. [S4]',
      citations: [{
        sourceId: 'S4',
        questionId: question.id,
        questionText: question.questionText,
        source: { subject: 'Chemistry', year: 2018, questionNumber: 49, page: 8 },
      }],
    },
    { role: 'user', content: 'Show me English questions.', citations: [] },
    {
      role: 'assistant',
      content: 'Here are some English questions. [S1]',
      citations: [{
        sourceId: 'S1',
        questionId: unrelatedQuestionId,
        questionText: 'An unrelated English question.',
      }],
    },
  ];

  const result = await service.answer({
    query: `I mean this: Chemistry, 2018, question 49, page 8. ${question.questionText}`,
    history,
  });

  assert.equal(calls.embeds, 0);
  assert.deepEqual(calls.search, []);
  const citedQuestionLookup = calls.questionLookups.find((lookup) =>
    lookup.where.id?.in,
  );
  assert.deepEqual(citedQuestionLookup.where, {
    id: { in: [question.id] },
    reviewStatus: 'PUBLISHED',
  });
  assert.equal(result.status, 'answered');
  assert.equal(result.retrievalMode, 'conversation');
  assert.equal(result.citations[0].questionId, question.id);
});

test('resolves a pasted source question even when recent citations are unrelated', async () => {
  const biologyQuestion = {
    ...question,
    id: '00000000-0000-4000-8000-000000000004',
    sourceFile: '2018/biology.jsonl',
    questionNumber: 41,
    year: 2018,
    subject: 'Biology',
    sourcePage: 7,
    answerKey: null,
    answerKeyVerified: false,
    explanation: null,
    explanationVerified: false,
    questionText: 'Suppose a biology teacher takes a sample of bacteria from a food and dissolves it in distilled water. If she wants to isolate the bacterium, what is the next direct procedure to accomplish her task?',
    choices: {
      A: 'Conduct gram staining to identify their feature',
      B: 'Count a colony and harvest target product',
      C: 'Perform serial dilution and grow in media',
      D: 'Identify bacterial morphology and grow in media',
    },
  };
  const unrelatedQuestion = {
    ...question,
    id: '00000000-0000-4000-8000-000000000005',
  };
  const { service, calls } = makeService({
    questions: [biologyQuestion, question, unrelatedQuestion],
    searchItems: [],
    generatedAnswer: 'The best answer is C: perform serial dilution and grow the sample in media. [S1]',
  });
  const history = [
    { role: 'user', content: 'What is the answer?', citations: [] },
    {
      role: 'assistant',
      content: 'Which question do you mean? [S1] [S2]',
      citations: [
        { sourceId: 'S1', questionId: question.id, questionText: question.questionText },
        { sourceId: 'S2', questionId: unrelatedQuestion.id, questionText: unrelatedQuestion.questionText },
      ],
    },
  ];
  const pastedQuestion = [
    'This question:1. **Source [S1]** – Biology, 2018, question 41, page 7',
    `*Question:* ${biologyQuestion.questionText}`,
  ].join('\n');

  const result = await service.answer({ query: pastedQuestion, history });

  assert.deepEqual(calls.questionLookups[0].where, {
    subject: { equals: 'Biology', mode: 'insensitive' },
    year: 2018,
    questionNumber: 41,
    reviewStatus: 'PUBLISHED',
  });
  assert.equal(calls.embeds, 0);
  assert.deepEqual(calls.search, []);
  assert.match(calls.context, /Question: Suppose a biology teacher takes a sample of bacteria/);
  assert.doesNotMatch(calls.context, /chemical change/);
  assert.equal(result.status, 'answered');
  assert.equal(result.retrievalMode, 'conversation');
  assert.equal(result.citations.length, 1);
  assert.equal(result.citations[0].questionId, biologyQuestion.id);
});

test('finds more questions related to the last cited question', async () => {
  const otherQuestion = {
    ...question,
    id: '00000000-0000-4000-8000-000000000003',
    sourceFile: '2017/physics.jsonl',
    questionNumber: 22,
    year: 2017,
    subject: 'Physics',
    questionText: 'How does Pascal principle apply to hydraulic brakes?',
  };
  const anchorText = 'How does Pascal principle apply to a hydraulic press?';
  const { service, calls } = makeService({
    questions: [question, otherQuestion],
    searchItems: [{ id: question.id }, { id: otherQuestion.id }],
  });
  const history = [
    { role: 'user', content: 'Explain this Physics question.', citations: [] },
    {
      role: 'assistant',
      content: 'This is an application of Pascal principle. Choice B is correct. [S1]',
      citations: [{
        sourceId: 'S1',
        questionId: question.id,
        questionText: anchorText,
        source: { subject: 'Physics', year: 2016, questionNumber: 21 },
      }],
    },
  ];

  const result = await service.answer({
    query: 'Is there other questions',
    history,
  });

  assert.deepEqual(calls.embeddingQueries, [anchorText]);
  assert.deepEqual(calls.search, [{
    query: 'pascal OR principle OR hydraulic OR press',
    subject: 'Physics',
    year: null,
    limit: 10,
    excludeQuestionIds: [question.id],
  }]);
  assert.match(calls.prompt, /other reviewed exam questions related/);
  assert.match(calls.context, /How does Pascal principle apply to hydraulic brakes/);
  assert.equal(result.status, 'answered');
  assert.equal(result.citations[0].questionId, otherQuestion.id);
});

test('resolves ordinal follow-ups from the last cited answer after an uncited reply', async () => {
  const { service, calls } = makeService();
  const secondQuestionId = '00000000-0000-4000-8000-000000000002';
  const history = [
    { role: 'user', content: 'Show me 2016 chemistry questions.', citations: [] },
    {
      role: 'assistant',
      content: 'Here are six chemistry questions. [S1] [S2]',
      citations: [
        { questionId: question.id },
        { questionId: secondQuestionId },
      ],
    },
    { role: 'user', content: 'Why is C wrong for the first question?', citations: [] },
    {
      role: 'assistant',
      content: 'I could not find a reviewed question relevant to that topic.',
      citations: [],
    },
  ];

  const result = await service.answer({
    query: 'For the first question why not C?',
    history,
  });

  assert.equal(calls.embeds, 0);
  assert.deepEqual(calls.search, []);
  assert.deepEqual(calls.questionLookups[0].where, {
    id: { in: [question.id] },
    reviewStatus: 'PUBLISHED',
  });
  assert.match(calls.context, /Verified answer key: A/);
  assert.match(calls.context, /Choices: A\. A new substance forms; B\. Matter disappears/);
  assert.equal(result.status, 'answered');
  assert.equal(result.retrievalMode, 'conversation');
  assert.equal(result.citations[0].questionId, question.id);
});
