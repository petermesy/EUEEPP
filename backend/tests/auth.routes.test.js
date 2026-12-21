const test = require('node:test');
const assert = require('node:assert/strict');
const request = require('supertest');
const { createApp } = require('../src/app');
const { HttpError } = require('../src/errors/http-error');

function createTestApp({ loginImpl = null, isProduction = false } = {}) {
  const calls = [];
  const authService = {
    async register(input) {
      calls.push(['register', input]);
      return { user: { id: 'student-1', email: input.email }, verificationRequired: true };
    },
    async verifyEmail(input) {
      calls.push(['verifyEmail', input]);
      return { accessToken: 'access-token', refreshToken: 'refresh-token' };
    },
    async resendEmailOtp(input) {
      calls.push(['resendEmailOtp', input]);
      return { message: 'If the account can receive a code, one has been sent.' };
    },
    async login(input) {
      calls.push(['login', input]);
      if (loginImpl) return loginImpl(input);
      return { accessToken: 'access-token', refreshToken: 'refresh-token' };
    },
    async refresh(input) {
      calls.push(['refresh', input]);
      return { accessToken: 'new-access', refreshToken: 'new-refresh' };
    },
    async logout(input) {
      calls.push(['logout', input]);
      return { message: 'Signed out.' };
    },
    async forgotPassword(input) {
      calls.push(['forgotPassword', input]);
      return { message: 'If an active account matches that phone number, a reset code has been sent to its registered email.' };
    },
    async verifyResetOtp(input) {
      calls.push(['verifyResetOtp', input]);
      return { verified: true };
    },
    async resetPassword(input) {
      calls.push(['resetPassword', input]);
      return { message: 'Password updated.' };
    },
    async authenticateAccessToken(token) {
      if (token !== 'valid-access') {
        const error = new Error('Authentication is required.');
        error.status = 401;
        throw error;
      }
      return { user: { id: 'student-1' }, sessionId: 'session-1' };
    },
    async getMe(userId) {
      calls.push(['getMe', userId]);
      return { id: userId, name: 'Student' };
    },
  };
  return { app: createApp({ authService, isProduction }), calls };
}

test('production auth rate limiting accepts the trusted cPanel proxy header', async () => {
  const { app } = createTestApp({ isProduction: true });

  const response = await request(app)
    .post('/api/v1/auth/login')
    .set('X-Forwarded-For', '203.0.113.10')
    .send({ phone: '+251912345678', password: 'secure-password' });

  assert.equal(response.status, 200);
});

test('login payment errors include structured payment instructions', async () => {
  const payment = {
    status: 'AWAITING_RECEIPT',
    reference: 'a'.repeat(43),
    amountEtb: 200,
    botUsername: 'EUEEPP_bot',
  };
  const { app } = createTestApp({
    loginImpl: async () => {
      throw new HttpError(403, 'Submit your payment to request account approval.', {
        code: 'PAYMENT_REQUIRED',
        payment,
      });
    },
  });

  const response = await request(app)
    .post('/api/v1/auth/login')
    .send({ phone: '+251912345678', password: 'secure-password' });

  assert.equal(response.status, 403);
  assert.equal(response.body.code, 'PAYMENT_REQUIRED');
  assert.deepEqual(response.body.payment, payment);
});

test('health endpoint responds without authentication', async () => {
  const { app } = createTestApp();
  const response = await request(app).get('/health');

  assert.equal(response.status, 200);
  assert.deepEqual(response.body, { status: 'ok' });
});

test('registration validates required SRS fields before calling the service', async () => {
  const { app, calls } = createTestApp();
  const invalid = await request(app)
    .post('/api/v1/auth/register')
    .send({ name: 'Student', phone: '0912345678', email: 'not-an-email' });

  assert.equal(invalid.status, 400);
  assert.equal(calls.length, 0);

  const response = await request(app)
    .post('/api/v1/auth/register')
    .send({
      name: 'Student Name',
      phone: '+251912345678',
      email: 'student@example.com',
      address: 'Addis Ababa',
      school: 'Example School',
      password: 'secure-password',
    });

  assert.equal(response.status, 201);
  assert.equal(response.body.data.verificationRequired, true);
  assert.equal(calls[0][1].phone, '+251912345678');
});

test('SRS verification, login, refresh, reset, and profile routes are exposed', async () => {
  const { app, calls } = createTestApp();
  const verify = await request(app)
    .post('/api/v1/auth/verify-email')
    .send({ email: 'student@example.com', otp: '123456' });
  const login = await request(app)
    .post('/api/v1/auth/login')
    .send({ phone: '+251912345678', password: 'secure-password' });
  const refresh = await request(app)
    .post('/api/v1/auth/refresh')
    .send({ refreshToken: 'r'.repeat(48) });
  const forgot = await request(app)
    .post('/api/v1/auth/forgot-password')
    .send({ phone: '+251912345678' });
  const verifiedReset = await request(app)
    .post('/api/v1/auth/verify-reset-otp')
    .send({ phone: '+251912345678', otp: '123456' });
  const reset = await request(app)
    .post('/api/v1/auth/reset-password')
    .send({
      phone: '+251912345678',
      otp: '123456',
      password: 'new-secure-password',
    });

  const me = await request(app)
    .get('/api/v1/auth/me')
    .set('Authorization', 'Bearer valid-access');

  assert.equal(verify.status, 200);
  assert.equal(login.status, 200);
  assert.equal(refresh.status, 200);
  assert.equal(forgot.status, 200);
  assert.equal(verifiedReset.status, 200);
  assert.equal(reset.status, 200);
  assert.equal(me.status, 200);
  assert.deepEqual(calls.map(([name]) => name), [
    'verifyEmail',
    'login',
    'refresh',
    'forgotPassword',
    'verifyResetOtp',
    'resetPassword',
    'getMe',
  ]);
});

test('normalizes local Ethiopian phone numbers before login', async () => {
  const { app, calls } = createTestApp();

  const response = await request(app)
    .post('/api/v1/auth/login')
    .send({ phone: '0912345678', password: 'secure-password' });

  assert.equal(response.status, 200);
  assert.deepEqual(calls[0], [
    'login',
    { phone: '+251912345678', password: 'secure-password' },
  ]);
});

test('profile is protected and logout revokes the authenticated session', async () => {
  const { app, calls } = createTestApp();
  const unauthorized = await request(app).get('/api/v1/auth/me');
  const response = await request(app)
    .post('/api/v1/auth/logout')
    .set('Authorization', 'Bearer valid-access')
    .send({});

  assert.equal(unauthorized.status, 401);
  assert.equal(response.status, 200);
  assert.equal(calls.at(-1)[0], 'logout');
  assert.equal(calls.at(-1)[1].sessionId, 'session-1');
});
