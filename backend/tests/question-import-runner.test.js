const test = require('node:test');
const assert = require('node:assert/strict');
const { importQuestionRecords } = require('../src/services/question-import-runner');

test('uploads image assets before linking them to the question record', async () => {
  const saved = [];
  const uploadCalls = [];
  const result = await importQuestionRecords({
    prisma: {
      examQuestion: {
        async findUnique() { return null; },
        async create(input) {
          saved.push(input.data);
          return input.data;
        },
      },
    },
    cloudinaryUploader: {
      async upload(input) {
        uploadCalls.push(input);
        return {
          publicId: 'questions/image-1.png',
          secureUrl: 'https://res.cloudinary.com/demo/image/upload/image-1.png',
        };
      },
      async destroy() {},
    },
    questions: [{
      sourceFile: '2017/2017_physics_questions.jsonl',
      sourceQuestionId: '3',
      questionText: 'See the diagram',
      choices: {},
      year: 2017,
      subject: 'Physics',
      reviewStatus: 'PUBLISHED',
      answerKeyVerified: true,
      explanationVerified: true,
      answerKey: 'B',
      explanation: 'Verified explanation.',
      hasVisuals: true,
      unsupportedVisuals: 0,
      images: [{
        buffer: Buffer.from('png'),
        originalFileName: 'question-3-1.png',
        mimeType: 'image/png',
        choiceLabel: 'B',
        label: null,
        displayOrder: 1,
      }],
    }],
  });

  assert.equal(result.inserted, 1);
  assert.equal(result.uploadedImages, 1);
  assert.equal(uploadCalls[0].resourceType, 'image');
  assert.equal(saved[0].images.create[0].choiceLabel, 'B');
  assert.equal(saved[0].images.create[0].fileUrl.startsWith('https:'), true);
  assert.equal('images' in saved[0], true);
  assert.equal(saved[0].reviewStatus, 'PUBLISHED');
  assert.equal(saved[0].answerKeyVerified, true);
  assert.equal(saved[0].explanationVerified, true);
  assert.equal('buffer' in saved[0].images.create[0], false);
});

test('updates changed question data and clears stale embeddings without reuploading unchanged images', async () => {
  let uploaded = false;
  const updates = [];
  const question = {
    sourceFile: '2017/questions.jsonl',
    sourceQuestionId: '3',
    questionNumber: 3,
    year: 2017,
    subject: 'Physics',
    grade: null,
    topic: null,
    questionText: 'Updated question text',
    choices: { A: 'First', B: 'Second' },
    passage: null,
    instructions: null,
    answerKey: 'B',
    answerKeyVerified: true,
    explanation: 'Updated explanation',
    explanationVerified: true,
    sourcePage: 2,
    hasVisuals: false,
    reviewStatus: 'PUBLISHED',
    images: [],
    unsupportedVisuals: 0,
  };
  const existing = {
    id: 'existing-id',
    ...question,
    questionText: 'Old question text',
    answerKey: 'A',
    explanation: 'Old explanation',
    images: [],
  };
  const result = await importQuestionRecords({
    prisma: {
      examQuestion: {
        async findUnique() { return existing; },
        async update(input) { updates.push(input); },
        async create() { throw new Error('must not create'); },
      },
    },
    cloudinaryUploader: {
      async upload() { uploaded = true; },
      async destroy() {},
    },
    questions: [question],
  });

  assert.equal(uploaded, false);
  assert.equal(result.updatedExisting, 1);
  assert.equal(result.unchanged, 0);
  assert.deepEqual(updates[0], {
    where: { id: 'existing-id' },
    data: {
      sourceFile: '2017/questions.jsonl',
      sourceQuestionId: '3',
      questionNumber: 3,
      year: 2017,
      subject: 'Physics',
      grade: null,
      topic: null,
      questionText: 'Updated question text',
      choices: { A: 'First', B: 'Second' },
      passage: null,
      instructions: null,
      answerKey: 'B',
      answerKeyVerified: true,
      explanation: 'Updated explanation',
      explanationVerified: true,
      sourcePage: 2,
      hasVisuals: false,
      reviewStatus: 'PUBLISHED',
      embedding: null,
    },
  });
});

test('replaces changed image links after uploading new assets, then cleans old assets', async () => {
  const updates = [];
  const destroyed = [];
  const oldImage = {
    label: null,
    choiceLabel: 'A',
    displayOrder: 1,
    mimeType: 'image/png',
    cloudinaryPublicId: 'questions/old.png',
  };
  const question = {
    sourceFile: '2017/questions.jsonl',
    sourceQuestionId: '3',
    questionNumber: 3,
    year: 2017,
    subject: 'Physics',
    grade: null,
    topic: null,
    questionText: 'Question text',
    choices: { A: 'First' },
    passage: null,
    instructions: null,
    answerKey: null,
    answerKeyVerified: false,
    explanation: null,
    explanationVerified: false,
    sourcePage: 2,
    hasVisuals: true,
    reviewStatus: 'PUBLISHED',
    unsupportedVisuals: 0,
    images: [{
      buffer: Buffer.from('new image'),
      originalFileName: 'question-3-1.png',
      mimeType: 'image/png',
      choiceLabel: 'B',
      label: null,
      displayOrder: 1,
    }],
  };
  const existing = {
    id: 'existing-id',
    ...question,
    images: [oldImage],
  };
  const result = await importQuestionRecords({
    prisma: {
      examQuestion: {
        async findUnique() { return existing; },
        async update(input) { updates.push(input); },
        async create() { throw new Error('must not create'); },
      },
    },
    cloudinaryUploader: {
      async upload() {
        return {
          publicId: 'questions/new.png',
          secureUrl: 'https://res.cloudinary.com/demo/image/upload/new.png',
        };
      },
      async destroy(publicId) { destroyed.push(publicId); },
    },
    questions: [question],
  });

  assert.equal(result.updatedExisting, 1);
  assert.equal(result.replacedImageSets, 1);
  assert.equal(result.uploadedImages, 1);
  assert.deepEqual(updates[0].data.images, {
    deleteMany: {},
    create: [{
      label: null,
      choiceLabel: 'B',
      displayOrder: 1,
      mimeType: 'image/png',
      cloudinaryPublicId: 'questions/new.png',
      fileUrl: 'https://res.cloudinary.com/demo/image/upload/new.png',
    }],
  });
  assert.deepEqual(destroyed, ['questions/old.png']);
});

test('does not write unchanged questions', async () => {
  const question = {
    sourceFile: '2017/questions.jsonl',
    sourceQuestionId: '3',
    questionNumber: 3,
    year: 2017,
    subject: 'Physics',
    grade: null,
    topic: null,
    questionText: 'Question text',
    choices: {},
    passage: null,
    instructions: null,
    answerKey: null,
    answerKeyVerified: false,
    explanation: null,
    explanationVerified: false,
    sourcePage: null,
    hasVisuals: false,
    reviewStatus: 'PUBLISHED',
    unsupportedVisuals: 0,
    images: [],
  };
  const result = await importQuestionRecords({
    prisma: {
      examQuestion: {
        async findUnique() { return { id: 'existing-id', ...question }; },
        async update() { throw new Error('unchanged row must not be updated'); },
        async create() { throw new Error('must not create'); },
      },
    },
    cloudinaryUploader: {
      async upload() { throw new Error('must not upload'); },
      async destroy() {},
    },
    questions: [question],
  });

  assert.equal(result.unchanged, 1);
  assert.equal(result.updatedExisting, 0);
});

test('force-refreshes image bytes when the source image metadata is unchanged', async () => {
  const updates = [];
  const destroyed = [];
  const image = {
    label: null,
    choiceLabel: null,
    displayOrder: 1,
    mimeType: 'image/png',
  };
  const question = {
    sourceFile: '2016/2016_Aptitude-Entrance-Exam.jsonl',
    sourceQuestionId: '16',
    questionNumber: 16,
    year: 2016,
    subject: 'Aptitude',
    grade: null,
    topic: null,
    questionText: 'Question text',
    choices: {},
    passage: null,
    instructions: null,
    answerKey: null,
    answerKeyVerified: false,
    explanation: null,
    explanationVerified: false,
    sourcePage: null,
    hasVisuals: true,
    reviewStatus: 'PUBLISHED',
    unsupportedVisuals: 0,
    images: [{
      ...image,
      buffer: Buffer.from('new image bytes'),
      originalFileName: 'question-16-1.png',
    }],
  };
  const result = await importQuestionRecords({
    prisma: {
      examQuestion: {
        async findUnique() {
          return {
            id: 'existing-id',
            ...question,
            images: [{ ...image, cloudinaryPublicId: 'questions/old.png' }],
          };
        },
        async update(input) { updates.push(input); },
        async create() { throw new Error('must not create'); },
      },
    },
    cloudinaryUploader: {
      async upload() {
        return {
          publicId: 'questions/refreshed.png',
          secureUrl: 'https://res.cloudinary.com/demo/image/upload/refreshed.png',
        };
      },
      async destroy(publicId) { destroyed.push(publicId); },
    },
    questions: [question],
    forceImageRefresh: (sourceFile) =>
      sourceFile === '2016/2016_Aptitude-Entrance-Exam.jsonl',
  });

  assert.equal(result.updatedExisting, 1);
  assert.equal(result.replacedImageSets, 1);
  assert.equal(result.uploadedImages, 1);
  assert.equal(
    updates[0].data.images.create[0].cloudinaryPublicId,
    'questions/refreshed.png',
  );
  assert.deepEqual(destroyed, ['questions/old.png']);
});
