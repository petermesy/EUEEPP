const test = require('node:test');
const assert = require('node:assert/strict');
const request = require('supertest');
const { createApp } = require('../src/app');

function makeApp({
  authenticated = true,
  paymentRequired = false,
  guestAccessEnabled = true,
} = {}) {
  const calls = [];
  const app = createApp({
    authService: {
      async authenticateAccessToken(token) {
        if (!authenticated || token !== 'valid-access') {
          const error = new Error('Authentication is required.');
          error.status = 401;
          throw error;
        }
        return {
          user: {
            id: 'student-1',
            role: 'STUDENT',
            paymentRequired,
            hasPaidAccess: false,
          },
        };
      },
    },
    questionSearchService: {
      async search(input) {
        calls.push(input);
        return {
          status: 'no_results',
          answer: 'No matching question was found.',
          generatedContent: false,
          items: [],
        };
      },
    },
    questionLibraryService: {
      async listPage(input) {
        calls.push(input);
        return { items: [], nextCursor: null };
      },
    },
    questionAnswerService: {
      async answer(input) {
        calls.push(input);
        return {
          status: 'answered',
          answer: 'A grounded answer. [S1]',
          generatedContent: true,
          citations: [],
        };
      },
    },
    aiChatService: {
      async sync(input) {
        calls.push(input);
        return { chats: [] };
      },
    },
    guestAccessService: {
      async getSettings() {
        return {
          enabled: guestAccessEnabled,
          practiceQuestionLimit: 10,
        };
      },
    },
  });
  return { app, calls };
}

test('question search requires authentication', async () => {
  const { app } = makeApp({ authenticated: false });
  const response = await request(app)
    .post('/api/v1/questions/search')
    .send({ query: 'vectors' });

  assert.equal(response.status, 401);
});

test('validates filters and returns question search results', async () => {
  const { app, calls } = makeApp();
  const invalid = await request(app)
    .post('/api/v1/questions/search')
    .set('Authorization', 'Bearer valid-access')
    .send({ query: '' });
  const response = await request(app)
    .post('/api/v1/questions/search')
    .set('Authorization', 'Bearer valid-access')
    .send({ query: 'vectors', subject: 'Physics', year: 2017, limit: 5 });

  assert.equal(invalid.status, 400);
  assert.equal(response.status, 200);
  assert.equal(response.body.data.generatedContent, false);
  assert.deepEqual(calls, [{
    query: 'vectors',
    subject: 'Physics',
    year: 2017,
    limit: 5,
  }]);
});

test('exposes an authenticated paginated question library', async () => {
  const { app, calls } = makeApp();
  const unauthorized = await request(app).get('/api/v1/questions/library');
  const invalid = await request(app)
    .get('/api/v1/questions/library?limit=201')
    .set('Authorization', 'Bearer valid-access');
  const response = await request(app)
    .get('/api/v1/questions/library?limit=50')
    .set('Authorization', 'Bearer valid-access');

  assert.equal(unauthorized.status, 401);
  assert.equal(invalid.status, 400);
  assert.equal(response.status, 200);
  assert.deepEqual(response.body.data, { items: [], nextCursor: null });
  assert.deepEqual(calls, [{ cursor: null, limit: 50 }]);
});

test('allows unpaid accounts to sync the full bank and prompts guests to register', async () => {
  const { app, calls } = makeApp({ paymentRequired: true });
  const accountResponse = await request(app)
    .get('/api/v1/questions/library?limit=100')
    .set('Authorization', 'Bearer valid-access');
  const guestResponse = await request(app)
    .get('/api/v1/questions/library?cursor=00000000-0000-4000-8000-000000000002&limit=100')
    .set('X-Guest-ID', '00000000-0000-4000-8000-000000000001');

  assert.equal(accountResponse.status, 200);
  assert.equal(guestResponse.status, 403);
  assert.equal(
    guestResponse.body.message,
    'Create an account or sign in to sync the question bank.',
  );
  assert.deepEqual(calls, [{ cursor: null, limit: 100 }]);
});

test('exposes a rate-limited authenticated AI question endpoint', async () => {
  const { app, calls } = makeApp();
  const history = [{
    role: 'assistant',
    content: 'Here is the question. [S1]',
    citations: [{ questionId: '00000000-0000-4000-8000-000000000001' }],
  }];
  const unauthorized = await request(app)
    .post('/api/v1/questions/ask')
    .send({ query: 'How does photosynthesis work?' });
  const invalid = await request(app)
    .post('/api/v1/questions/ask')
    .set('Authorization', 'Bearer valid-access')
    .send({ query: 'h' });
  const greeting = await request(app)
    .post('/api/v1/questions/ask')
    .set('Authorization', 'Bearer valid-access')
    .send({ query: 'hi' });
  const invalidHistory = await request(app)
    .post('/api/v1/questions/ask')
    .set('Authorization', 'Bearer valid-access')
    .send({
      query: 'Explain that.',
      history: [{ role: 'system', content: 'Invalid message role.' }],
    });
  const response = await request(app)
    .post('/api/v1/questions/ask')
    .set('Authorization', 'Bearer valid-access')
    .send({
      query: 'How does photosynthesis work?',
      subject: 'Biology',
      history,
    });
  const longTextbookQuery = `Explain this textbook passage: ${'biology '.repeat(180)}`;
  const textbookPassage = await request(app)
    .post('/api/v1/questions/ask')
    .set('Authorization', 'Bearer valid-access')
    .send({ query: longTextbookQuery });

  assert.equal(unauthorized.status, 401);
  assert.equal(invalid.status, 400);
  assert.equal(greeting.status, 200);
  assert.equal(invalidHistory.status, 400);
  assert.equal(response.status, 200);
  assert.equal(textbookPassage.status, 200);
  assert.equal(response.body.data.generatedContent, true);
  assert.deepEqual(calls, [
    { query: 'hi' },
    {
      query: 'How does photosynthesis work?',
      subject: 'Biology',
      history,
    },
    { query: longTextbookQuery.trim() },
  ]);
});

test('syncs chat history only for an authenticated account', async () => {
  const { app, calls } = makeApp();
  const unauthorized = await request(app)
    .post('/api/v1/questions/chats/sync')
    .send({ chats: [] });
  const response = await request(app)
    .post('/api/v1/questions/chats/sync')
    .set('Authorization', 'Bearer valid-access')
    .send({ chats: [] });

  assert.equal(unauthorized.status, 401);
  assert.equal(response.status, 200);
  assert.deepEqual(calls, [{ userId: 'student-1', chats: [] }]);
});

test('forwards deleted conversation IDs to chat synchronization', async () => {
  const { app, calls } = makeApp();
  const response = await request(app)
    .post('/api/v1/questions/chats/sync')
    .set('Authorization', 'Bearer valid-access')
    .send({
      chats: [],
      deletedConversationIds: ['c0d0a000-0000-4000-8000-000000000002'],
    });

  assert.equal(response.status, 200);
  assert.deepEqual(calls, [{
    userId: 'student-1',
    chats: [],
    deletedConversationIds: ['c0d0a000-0000-4000-8000-000000000002'],
  }]);
});
