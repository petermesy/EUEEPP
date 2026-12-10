const test = require('node:test');
const assert = require('node:assert/strict');
const { createAdminService } = require('../src/services/admin.service');

test('lists only verified accounts awaiting admin approval', async () => {
  let query;
  const service = createAdminService({
    prisma: {
      user: {
        async findMany(input) {
          query = input;
          return [];
        },
      },
    },
    cloudinaryUploader: {},
  });

  assert.deepEqual(await service.listPendingUsers(), []);
  assert.deepEqual(query.where, { status: 'PENDING_ADMIN_APPROVAL' });
  assert.equal(query.take, 10);
  assert.equal(query.select.passwordHash, undefined);
});

test('approves only users still awaiting admin approval', async () => {
  let query;
  const service = createAdminService({
    prisma: {
      user: {
        async updateMany(input) {
          query = input;
          return { count: 1 };
        },
      },
    },
    cloudinaryUploader: {},
  });

  assert.equal(await service.approveUser('user-id'), true);
  assert.deepEqual(query, {
    where: { id: 'user-id', status: 'PENDING_ADMIN_APPROVAL' },
    data: { status: 'ACTIVE' },
  });
});

test('stores uploaded Cloudinary metadata in the study materials catalog', async () => {
  let createInput;
  const service = createAdminService({
    prisma: {
      studyMaterial: {
        async create(input) {
          createInput = input;
          return input.data;
        },
      },
    },
    cloudinaryUploader: {
      async upload() {
        return {
          publicId: 'materials/question.pdf',
          secureUrl: 'https://res.cloudinary.com/demo/raw/upload/question.pdf',
        };
      },
    },
  });
  const buffer = Buffer.from('%PDF-1.7');

  const material = await service.uploadMaterial({
    title: '2017 Biology Exam',
    type: 'QUESTION_PAPER',
    subject: 'Biology',
    grade: '12',
    examYear: 2017,
    buffer,
    originalFileName: 'biology.pdf',
    mimeType: 'application/pdf',
    telegramId: '12345',
  });

  assert.equal(createInput.data.cloudinaryPublicId, 'materials/question.pdf');
  assert.equal(createInput.data.fileSizeBytes, buffer.length);
  assert.equal(material.uploadedByTelegramId, '12345');
  assert.equal(createInput.data.uploadedByTelegramId, '12345');
  assert.equal(createInput.data.uploadedByUserId, null);
});

test('removes the uploaded PDF from Cloudinary if saving its record fails', async () => {
  const destroyed = [];
  const service = createAdminService({
    prisma: {
      studyMaterial: {
        async create() {
          throw new Error('Database unavailable');
        },
      },
    },
    cloudinaryUploader: {
      async upload() {
        return {
          publicId: 'materials/question.pdf',
          secureUrl: 'https://res.cloudinary.com/demo/raw/upload/question.pdf',
        };
      },
      async destroy(publicId, resourceType) {
        destroyed.push({ publicId, resourceType });
      },
    },
  });

  await assert.rejects(
    service.uploadMaterial({
      title: '2018 Physics Exam',
      type: 'QUESTION_PAPER',
      subject: 'Physics',
      grade: '12',
      examYear: 2018,
      buffer: Buffer.from('%PDF-1.7'),
      originalFileName: 'physics.pdf',
      mimeType: 'application/pdf',
      uploadedByUserId: 'admin-id',
    }),
    /Database unavailable/,
  );
  assert.deepEqual(destroyed, [{
    publicId: 'materials/question.pdf',
    resourceType: 'raw',
  }]);
});
