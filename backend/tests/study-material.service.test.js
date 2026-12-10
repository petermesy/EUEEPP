const test = require('node:test');
const assert = require('node:assert/strict');
const { createStudyMaterialService } = require('../src/services/study-material.service');

test('lists only textbook records with the fields the student library needs', async () => {
  let query;
  const textbook = {
    id: 'book-1',
    title: 'Grade 9 Physics',
    type: 'TEXTBOOK',
    subject: 'Physics',
    grade: '9',
    examYear: null,
    fileUrl: 'https://res.cloudinary.com/demo/raw/upload/book.pdf',
    uploadedByTelegramId: 'private-admin-id',
  };
  const service = createStudyMaterialService({
    prisma: {
      studyMaterial: {
        async findMany(input) {
          query = input;
          return [textbook];
        },
      },
    },
  });

  const result = await service.listTextbooks();

  assert.deepEqual(query.where, { type: 'TEXTBOOK' });
  assert.equal(query.select.uploadedByTelegramId, undefined);
  assert.deepEqual(result.items, [{
    id: 'book-1',
    title: 'Grade 9 Physics',
    subject: 'Physics',
    grade: '9',
    examYear: null,
    fileUrl: 'https://res.cloudinary.com/demo/raw/upload/book.pdf',
  }]);
});
