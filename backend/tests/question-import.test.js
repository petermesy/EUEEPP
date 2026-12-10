const test = require('node:test');
const assert = require('node:assert/strict');
const os = require('node:os');
const path = require('node:path');
const fs = require('node:fs/promises');
const {
  inferSource,
  normalizeRecord,
  parseQuestionFiles,
  requiresVisualAsset,
} = require('../src/services/question-import');

test('infers year from filename before folder and normalizes subject', () => {
  assert.deepEqual(
    inferSource(
      '/data/2016/biology_2018_questions.jsonl',
      '/data',
    ),
    {
      sourceFile: '2016/biology_2018_questions.jsonl',
      year: 2018,
      subject: 'Biology',
    },
  );
  assert.deepEqual(
    inferSource('/data/2017/2017_Scholastic_Aptitude.jsonl', '/data'),
    {
      sourceFile: '2017/2017_Scholastic_Aptitude.jsonl',
      year: 2017,
      subject: 'Aptitude',
    },
  );
});

test('normalizes reviewed questions and verifies supplied answers and explanations', () => {
  const question = normalizeRecord({
    question_id: 7,
    question: '  Which answer?  ',
    choices: { A: 'First', B: null, broken: 'ignored' },
    answer: 'A',
    explanation: 'A proposed explanation.',
    page: 3,
    contains_diagram: true,
    visuals: [{ data: 'image bytes' }],
  }, {
    sourceFile: '2017/2017_biology_questions.jsonl',
    year: 2017,
    subject: 'Biology',
  }, 1);

  assert.equal(question.questionText, 'Which answer?');
  assert.deepEqual(question.choices, { A: 'First', B: null });
  assert.equal(question.answerKey, 'A');
  assert.equal(question.answerKeyVerified, true);
  assert.equal(question.explanationVerified, true);
  assert.equal(question.reviewStatus, 'PUBLISHED');
  assert.equal(question.hasVisuals, true);
});

test('keeps questions flagged for manual review out of the published bank', () => {
  const question = normalizeRecord({
    question_id: 8,
    question: 'Needs a human review.',
    manual_review_required: true,
  }, {
    sourceFile: '2017/2017_biology_questions.jsonl',
    year: 2017,
    subject: 'Biology',
  }, 1);

  assert.equal(question.reviewStatus, 'NEEDS_REVIEW');
});

test('removes NUL bytes from question text and choices before database import', () => {
  const question = normalizeRecord({
    question_id: 9,
    question: 'Choose\u0000the correct answer.',
    choices: { A: 'First\u0000choice' },
    explanation: 'A\u0000verified explanation.',
  }, {
    sourceFile: '2018/2018_physics_questions.jsonl',
    year: 2018,
    subject: 'Physics',
  }, 1);

  assert.equal(question.questionText, 'Choose the correct answer.');
  assert.deepEqual(question.choices, { A: 'First choice' });
  assert.equal(question.explanation, 'A verified explanation.');
});

test('skips redundant text-crop images but keeps equations and diagrams', () => {
  const png = Buffer.from('89504e470d0a1a0a00000000', 'hex').toString('base64');
  const source = {
    type: 'image/png',
    encoding: 'base64',
    data: png,
  };
  const textOnly = normalizeRecord({
    question_id: 6,
    question: 'Which of the following tells the exact number of atoms?',
    choices: {
      A: 'Molecular mass',
      B: 'Empirical formula',
      C: 'Formula mass',
      D: 'Molecular formula',
    },
    visuals: [source],
  }, {
    sourceFile: '2018/2018_chemistry_questions.jsonl',
    year: 2018,
    subject: 'Chemistry',
  }, 6);
  const equation = normalizeRecord({
    question_id: 7,
    question: 'Solve the equation H2SO4 + NaOH = ?',
    visuals: [source],
  }, {
    sourceFile: '2018/2018_chemistry_questions.jsonl',
    year: 2018,
    subject: 'Chemistry',
  }, 7);
  const diagram = normalizeRecord({
    question_id: 8,
    question: 'Which diagram shows the correct structure?',
    visuals: [source],
  }, {
    sourceFile: '2018/2018_chemistry_questions.jsonl',
    year: 2018,
    subject: 'Chemistry',
  }, 8);

  assert.equal(textOnly.images.length, 0);
  assert.equal(textOnly.hasVisuals, false);
  assert.equal(equation.images.length, 1);
  assert.equal(equation.hasVisuals, true);
  assert.equal(diagram.images.length, 1);
  assert.equal(diagram.hasVisuals, true);
});

test('keeps referenced data tables but filters ordinary text-only crops', () => {
  const png = Buffer.from('89504e470d0a1a0a00000000', 'hex').toString('base64');
  const visual = {
    type: 'image/png',
    encoding: 'base64',
    data: png,
  };
  const table = normalizeRecord({
    question_id: 38,
    question: 'The following table shows the density of each substance.',
    choices: { A: 'Water', B: 'Gold', C: 'Ice', D: 'Iron' },
    visuals: [visual],
  }, {
    sourceFile: '2016/2016_physics_questions.jsonl',
    year: 2016,
    subject: 'Physics',
  }, 38);
  const textOnly = normalizeRecord({
    question_id: 31,
    question: 'A book is resting on the surface of a table.',
    choices: { A: 'At rest', B: 'Moving', C: 'Accelerating', D: 'Falling' },
    visuals: [visual],
  }, {
    sourceFile: '2018/2018_physics_questions.jsonl',
    year: 2018,
    subject: 'Physics',
  }, 31);

  assert.equal(requiresVisualAsset({ question: table.questionText }), true);
  assert.equal(table.images.length, 1);
  assert.equal(textOnly.images.length, 0);
  assert.equal(textOnly.hasVisuals, false);
});

test('does not mistake exam-year footers for mathematical fractions', () => {
  for (const footer of ['2016/2024', '2018/2026']) {
    assert.equal(
      requiresVisualAsset({
        question: `ESSLCE–Physics ${footer} EAES`,
        choices: {
          A: '{red, blue, orange}',
          B: '{blue, green, red}',
          C: '{green, blue, black}',
          D: '{red, green, yellow}',
        },
      }),
      false,
    );
  }
  assert.equal(requiresVisualAsset({ question: 'Calculate 1/2 of 16.' }), true);
});

test('parses JSONL and reports invalid or incomplete questions', async () => {
  const root = await fs.mkdtemp(path.join(os.tmpdir(), 'euee-questions-'));
  try {
    const yearDirectory = path.join(root, '2020');
    await fs.mkdir(yearDirectory);
    await fs.writeFile(
      path.join(yearDirectory, '2020_physics_questions.jsonl'),
      [
        JSON.stringify({ question_id: 1, question: 'A valid question', choices: { A: 'x' } }),
        JSON.stringify({ question_id: 2, question: '   ' }),
        '{invalid json',
      ].join('\n'),
    );
    const result = await parseQuestionFiles(root);

    assert.equal(result.questions.length, 1);
    assert.equal(result.questions[0].year, 2020);
    assert.equal(result.questions[0].subject, 'Physics');
    assert.equal(result.questions[0].reviewStatus, 'PUBLISHED');
    assert.equal(result.questions[0].answerKeyVerified, false);
    assert.equal(result.questions[0].explanationVerified, false);
    assert.equal(result.report.skippedMissingQuestion, 1);
    assert.equal(result.report.invalidJson, 1);
    assert.equal(result.report.missingAnswerKey, 1);
  } finally {
    await fs.rm(root, { recursive: true, force: true });
  }
});

test('decodes supported base64 PNGs and rejects mislabeled image bytes', () => {
  const pngBytes = Buffer.from('89504e470d0a1a0a00000000', 'hex');
  const valid = normalizeRecord({
    question_id: 3,
    question: 'See the diagram',
    visuals: [{
      type: 'image/png',
      encoding: 'base64',
      data: pngBytes.toString('base64'),
    }],
    choice_visuals: {
      B: [{
        type: 'image/png',
        encoding: 'base64',
        data: pngBytes.toString('base64'),
      }],
    },
  }, {
    sourceFile: '2017/2017_physics_questions.jsonl',
    year: 2017,
    subject: 'Physics',
  }, 1);
  const invalid = normalizeRecord({
    question_id: 4,
    question: 'Image is not PNG',
    visuals: [{
      type: 'image/png',
      encoding: 'base64',
      data: Buffer.from('not a png').toString('base64'),
    }],
  }, {
    sourceFile: '2017/2017_physics_questions.jsonl',
    year: 2017,
    subject: 'Physics',
  }, 2);

  assert.equal(valid.images.length, 2);
  assert.equal(valid.images[0].mimeType, 'image/png');
  assert.equal(valid.images.some((image) => image.choiceLabel === 'B'), true);
  assert.equal(valid.hasVisuals, true);
  assert.equal(invalid.images.length, 0);
  assert.equal(invalid.unsupportedVisuals, 1);
  assert.equal(invalid.hasVisuals, true);
});

test('associates zero-based choice image references with their options', () => {
  const png = Buffer.from('89504e470d0a1a0a00000000', 'hex').toString('base64');
  const question = normalizeRecord({
    question_id: 39,
    question: 'Choose the diagram.',
    visuals: [0, 1, 2, 3].map(() => ({
      type: 'image/png',
      encoding: 'base64',
      data: png,
    })),
    choice_visuals: { A: [2], B: [0], C: [3], D: [1] },
  }, {
    sourceFile: '2018/2018_Scholastic_Aptitude.jsonl',
    year: 2018,
    subject: 'Aptitude',
  }, 39);

  assert.deepEqual(
    question.images.map((image) => image.choiceLabel),
    ['B', 'D', 'A', 'C'],
  );
  assert.equal(question.unsupportedVisuals, 0);
});

test('prefers one complete-question image over legacy crops and choice visuals', () => {
  const crop = Buffer.from('89504e470d0a1a0a00000001', 'hex');
  const complete = Buffer.from('89504e470d0a1a0a00000002', 'hex');
  const question = normalizeRecord({
    question_id: 27,
    question: 'Choose the correct graph.',
    choices: { A: null, B: null, C: null, D: null },
    visuals: [
      {
        type: 'image/png',
        encoding: 'base64',
        data: crop.toString('base64'),
        label: 'question-stem',
      },
      {
        type: 'image/png',
        encoding: 'base64',
        data: complete.toString('base64'),
        label: 'complete-question',
      },
      {
        type: 'image/png',
        encoding: 'base64',
        data: crop.toString('base64'),
        label: 'choice',
      },
    ],
    choice_visuals: { A: [2], B: [0] },
  }, {
    sourceFile: '2017/2017_mathematics_questions.jsonl',
    year: 2017,
    subject: 'Mathematics',
  }, 27);

  assert.equal(question.hasVisuals, true);
  assert.equal(question.images.length, 1);
  assert.equal(question.images[0].label, 'complete-question');
  assert.deepEqual(question.images[0].buffer, complete);
  assert.equal(question.unsupportedVisuals, 0);
});
