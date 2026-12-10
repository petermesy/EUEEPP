const test = require('node:test');
const assert = require('node:assert/strict');
const request = require('supertest');
const { createApp } = require('../src/app');

function makeApp({ authenticated = true } = {}) {
  const calls = [];
  const app = createApp({
    authService: {
      async authenticateAccessToken(token) {
        if (!authenticated || token !== 'valid-access') {
          const error = new Error('Authentication is required.');
          error.status = 401;
          throw error;
        }
        return { user: { id: 'student-1', role: 'STUDENT' } };
      },
    },
    studyMaterialService: {
      async listTextbooks() {
        calls.push('listTextbooks');
        return { items: [] };
      },
    },
  });
  return { app, calls };
}

test('requires authentication to list the textbook catalog', async () => {
  const { app, calls } = makeApp({ authenticated: false });

  const response = await request(app).get('/api/v1/library/textbooks');

  assert.equal(response.status, 401);
  assert.deepEqual(calls, []);
});

test('returns the textbook catalog to an authenticated student', async () => {
  const { app, calls } = makeApp();

  const response = await request(app)
    .get('/api/v1/library/textbooks')
    .set('Authorization', 'Bearer valid-access');

  assert.equal(response.status, 200);
  assert.deepEqual(response.body.data, { items: [] });
  assert.deepEqual(calls, ['listTextbooks']);
});
