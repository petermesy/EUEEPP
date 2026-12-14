const test = require('node:test');
const assert = require('node:assert/strict');
const request = require('supertest');
const { createApp } = require('../src/app');

function makeApp({ user } = {}) {
  const consumed = [];
  const guestAccessService = {
    async getSettings() {
      return { enabled: true };
    },
    async consumeSampleExercise(id) {
      consumed.push(['guest', id]);
      return { used: 1, limit: 1 };
    },
    async consumeAccountSampleExercise(id) {
      consumed.push(['account', id]);
      return { used: 1, limit: 1 };
    },
  };
  const app = createApp({
    authService: {
      async authenticateAccessToken(token) {
        if (token !== 'valid-access' || !user) {
          throw new Error('Authentication is required.');
        }
        return { user };
      },
    },
    guestAccessService,
  });
  return { app, consumed };
}

test('exposes guest settings without authentication', async () => {
  const { app } = makeApp();

  const response = await request(app).get('/api/v1/guest/access-settings');

  assert.equal(response.status, 200);
  assert.deepEqual(response.body.data, { enabled: true });
});

test('consumes sample limits for a valid guest installation', async () => {
  const { app, consumed } = makeApp();
  const installationId = '123e4567-e89b-42d3-a456-426614174000';

  const response = await request(app)
    .post('/api/v1/guest/sample-exercise')
    .set('X-Guest-ID', installationId);

  assert.equal(response.status, 200);
  assert.deepEqual(consumed, [['guest', installationId]]);
});

test('uses account quotas for authenticated free accounts', async () => {
  const { app, consumed } = makeApp({
    user: {
      id: 'student-1',
      role: 'STUDENT',
      paymentRequired: true,
      hasPaidAccess: false,
    },
  });

  const response = await request(app)
    .post('/api/v1/guest/sample-exercise')
    .set('Authorization', 'Bearer valid-access');

  assert.equal(response.status, 200);
  assert.deepEqual(consumed, [['account', 'student-1']]);
});
