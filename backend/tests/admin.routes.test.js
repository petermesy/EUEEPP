const test = require('node:test');
const assert = require('node:assert/strict');
const request = require('supertest');
const { createApp } = require('../src/app');
const { HttpError } = require('../src/errors/http-error');
const { MAX_PDF_BYTES } = require('../src/routes/admin.routes');

function makeApp({
  authenticated = true,
  role = 'ADMIN',
  paymentService = {
    async getSettings() {
      return { paymentRequired: false };
    },
    async setRequired(paymentRequired) {
      return { paymentRequired };
    },
  },
  guestAccessService,
} = {}) {
  const uploads = [];
  const app = createApp({
    authService: {
      async authenticateAccessToken(token) {
        if (!authenticated || token !== 'valid-access') {
          throw new HttpError(401, 'Authentication is required.');
        }
        return { user: { id: 'admin-user-id', role } };
      },
    },
    adminService: {
      async uploadMaterial(input) {
        uploads.push(input);
        return {
          id: 'material-id',
          ...input,
          fileUrl: 'https://res.cloudinary.com/demo/raw/upload/material.pdf',
          fileSizeBytes: input.buffer.length,
        };
      },
    },
    paymentService,
    guestAccessService,
  });
  return { app, uploads };
}

test('only administrators can read or change payment settings', async () => {
  let settingsRead = false;
  const { app } = makeApp({
    role: 'CONTENT_MANAGER',
    paymentService: {
      async getSettings() {
        settingsRead = true;
        return { paymentRequired: false };
      },
      async setRequired() {
        settingsRead = true;
        return { paymentRequired: true };
      },
    },
  });

  const getResponse = await request(app)
    .get('/api/v1/admin/payment-settings')
    .set('Authorization', 'Bearer valid-access');
  const putResponse = await request(app)
    .put('/api/v1/admin/payment-settings')
    .set('Authorization', 'Bearer valid-access')
    .send({ paymentRequired: true });

  assert.equal(getResponse.status, 403);
  assert.equal(putResponse.status, 403);
  assert.equal(settingsRead, false);
});

test('only administrators can read or change guest-access settings', async () => {
  let settingsRead = false;
  const { app } = makeApp({
    role: 'CONTENT_MANAGER',
    guestAccessService: {
      async getSettings() {
        settingsRead = true;
        return {};
      },
      async setSettings() {
        settingsRead = true;
        return {};
      },
    },
  });

  const getResponse = await request(app)
    .get('/api/v1/admin/guest-access-settings')
    .set('Authorization', 'Bearer valid-access');
  const putResponse = await request(app)
    .put('/api/v1/admin/guest-access-settings')
    .set('Authorization', 'Bearer valid-access')
    .send({});

  assert.equal(getResponse.status, 403);
  assert.equal(putResponse.status, 403);
  assert.equal(settingsRead, false);
});

test('persists guest-access settings through the admin API', async () => {
  const settings = {
    enabled: true,
    aiQuestionsPerDay: 3,
    sampleExercisesPerDay: 1,
    practiceQuestionLimit: 10,
    textbookPreviewCount: 1,
    textbookPreviewPages: 5,
  };
  const { app } = makeApp({
    guestAccessService: {
      async getSettings() {
        return settings;
      },
      async setSettings(nextSettings) {
        return nextSettings;
      },
    },
  });

  const response = await request(app)
    .put('/api/v1/admin/guest-access-settings')
    .set('Authorization', 'Bearer valid-access')
    .send(settings);

  assert.equal(response.status, 200);
  assert.deepEqual(response.body.data, settings);
});

test('persists payment settings and rejects non-boolean values', async () => {
  const savedSettings = [];
  const { app } = makeApp({
    paymentService: {
      async getSettings() {
        return { paymentRequired: false };
      },
      async setRequired(paymentRequired) {
        savedSettings.push(paymentRequired);
        return { paymentRequired };
      },
    },
  });

  const getResponse = await request(app)
    .get('/api/v1/admin/payment-settings')
    .set('Authorization', 'Bearer valid-access');
  const putResponse = await request(app)
    .put('/api/v1/admin/payment-settings')
    .set('Authorization', 'Bearer valid-access')
    .send({ paymentRequired: true });
  const invalidResponse = await request(app)
    .put('/api/v1/admin/payment-settings')
    .set('Authorization', 'Bearer valid-access')
    .send({ paymentRequired: 'true' });

  assert.equal(getResponse.status, 200);
  assert.deepEqual(getResponse.body.data, { paymentRequired: false });
  assert.equal(putResponse.status, 200);
  assert.deepEqual(putResponse.body.data, { paymentRequired: true });
  assert.deepEqual(savedSettings, [true]);
  assert.equal(invalidResponse.status, 400);
});

function uploadRequest(app) {
  return request(app)
    .post('/api/v1/admin/materials')
    .set('Authorization', 'Bearer valid-access')
    .set('Content-Type', 'application/pdf')
    .set('X-Material-Title', encodeURIComponent('Grade 12 Physics Textbook'))
    .set('X-Material-Type', 'TEXTBOOK')
    .set('X-Material-Subject', 'Physics')
    .set('X-Material-Grade', '12')
    .set('X-Material-Filename', encodeURIComponent('physics-textbook.pdf'))
    .send(Buffer.from('%PDF-1.7\nPDF data'));
}

test('requires authentication before accepting a study material upload', async () => {
  const { app, uploads } = makeApp({ authenticated: false });

  const response = await request(app)
    .post('/api/v1/admin/materials')
    .set('Content-Type', 'application/pdf')
    .send(Buffer.from('%PDF-1.7'));

  assert.equal(response.status, 401);
  assert.deepEqual(uploads, []);
});

test('rejects student upload attempts before reading PDF content', async () => {
  const { app, uploads } = makeApp({ role: 'STUDENT' });

  const response = await uploadRequest(app);

  assert.equal(response.status, 403);
  assert.deepEqual(uploads, []);
});

test('uploads valid PDFs for content managers and saves the actor identity', async () => {
  const { app, uploads } = makeApp({ role: 'CONTENT_MANAGER' });

  const response = await uploadRequest(app);

  assert.equal(response.status, 201);
  assert.equal(response.body.data.id, 'material-id');
  assert.equal(response.body.data.type, 'TEXTBOOK');
  assert.equal(response.body.data.examYear, null);
  assert.equal(uploads.length, 1);
  assert.equal(uploads[0].type, 'TEXTBOOK');
  assert.equal(uploads[0].uploadedByUserId, 'admin-user-id');
  assert.equal(uploads[0].uploadedByTelegramId, undefined);
  assert.equal(uploads[0].originalFileName, 'physics-textbook.pdf');
  assert.deepEqual(uploads[0].buffer, Buffer.from('%PDF-1.7\nPDF data'));
});

test('rejects question-paper uploads through the textbook uploader', async () => {
  const { app, uploads } = makeApp();
  const response = await uploadRequest(app)
    .set('X-Material-Type', 'QUESTION_PAPER');

  assert.equal(response.status, 400);
  assert.match(response.body.message, /only accepts textbooks/i);
  assert.deepEqual(uploads, []);
});

test('rejects non-PDF content and invalid material metadata', async () => {
  const { app, uploads } = makeApp();
  const invalidPdf = await request(app)
    .post('/api/v1/admin/materials')
    .set('Authorization', 'Bearer valid-access')
    .set('Content-Type', 'application/pdf')
    .set('X-Material-Title', 'A physics paper')
    .set('X-Material-Type', 'QUESTION_PAPER')
    .set('X-Material-Subject', 'Physics')
    .set('X-Material-Grade', '12')
    .set('X-Material-Filename', 'paper.pdf')
    .send(Buffer.from('not a PDF'));
  const invalidMetadata = await request(app)
    .post('/api/v1/admin/materials')
    .set('Authorization', 'Bearer valid-access')
    .set('Content-Type', 'application/pdf')
    .set('X-Material-Title', 'A physics paper')
    .set('X-Material-Type', 'TEXTBOOK')
    .set('X-Material-Subject', 'Physics')
    .set('X-Material-Grade', '-')
    .set('X-Material-Filename', 'paper.pdf')
    .send(Buffer.from('%PDF-1.7'));

  assert.equal(invalidPdf.status, 400);
  assert.equal(invalidMetadata.status, 400);
  assert.deepEqual(uploads, []);
});

test('rejects non-PDF content types', async () => {
  const { app, uploads } = makeApp();
  const response = await request(app)
    .post('/api/v1/admin/materials')
    .set('Authorization', 'Bearer valid-access')
    .set('Content-Type', 'application/octet-stream')
    .send(Buffer.from('%PDF-1.7'));

  assert.equal(response.status, 415);
  assert.deepEqual(uploads, []);
});

test('rejects PDFs larger than 100 MB', async () => {
  const { app, uploads } = makeApp();
  const pdf = Buffer.alloc(MAX_PDF_BYTES + 1, 0x20);
  pdf.write('%PDF-1.7');
  const response = await request(app)
    .post('/api/v1/admin/materials')
    .set('Authorization', 'Bearer valid-access')
    .set('Content-Type', 'application/pdf')
    .send(pdf);

  assert.equal(response.status, 413);
  assert.deepEqual(uploads, []);
});
