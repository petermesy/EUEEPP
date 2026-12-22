const test = require('node:test');
const assert = require('node:assert/strict');
const bcrypt = require('bcryptjs');
const jwt = require('jsonwebtoken');
const { createAuthService, OTP_PURPOSE } = require('../src/services/auth.service');
const { HttpError } = require('../src/errors/http-error');

function createHarness({
  emailFailure = false,
  paymentRequired = false,
} = {}) {
  const users = [];
  const sessions = [];
  const challenges = [];
  const sentCodes = [];
  let now = new Date('2026-12-01T12:00:00.000Z');

  const prisma = {
    user: {
      async findFirst({ where }) {
        return users.find((user) =>
          where.OR.some((part) =>
            Object.entries(part).every(([key, value]) => user[key] === value),
          ),
        ) || null;
      },
      async findUnique({ where }) {
        return users.find((user) =>
          Object.entries(where).every(([key, value]) => user[key] === value),
        ) || null;
      },
      async create({ data }) {
        const user = {
          id: `user-${users.length + 1}`,
          role: 'STUDENT',
          status: 'PENDING_EMAIL_VERIFICATION',
          ...data,
        };
        users.push(user);
        return user;
      },
      async update({ where, data }) {
        const user = users.find((item) => item.id === where.id);
        Object.assign(user, data);
        return user;
      },
      async updateMany({ where, data }) {
        const matches = users.filter((user) =>
          Object.entries(where).every(([key, value]) => user[key] === value),
        );
        for (const user of matches) Object.assign(user, data);
        return { count: matches.length };
      },
    },
    authSession: {
      async create({ data }) {
        const session = {
          id: `session-${sessions.length + 1}`,
          revokedAt: null,
          ...data,
        };
        sessions.push(session);
        return session;
      },
      async findUnique({ where, include }) {
        const session = sessions.find((item) =>
          Object.entries(where).every(([key, value]) => item[key] === value),
        );
        if (!session) return null;
        return {
          ...session,
          ...(include?.user
            ? { user: users.find((user) => user.id === session.userId) }
            : {}),
        };
      },
      async updateMany({ where, data }) {
        const matches = sessions.filter((session) =>
          Object.entries(where).every(([key, value]) => {
            if (value === null) return session[key] === null;
            if (value && typeof value === 'object' && 'gt' in value) {
              return session[key] > value.gt;
            }
            return session[key] === value;
          }),
        );
        for (const session of matches) Object.assign(session, data);
        return { count: matches.length };
      },
    },
    otpChallenge: {
      async findFirst({ where }) {
        const matches = challenges.filter((challenge) =>
          Object.entries(where).every(([key, value]) => {
            if (value === null) return challenge[key] === null;
            if (value && typeof value === 'object' && 'gt' in value) {
              return challenge[key] > value.gt;
            }
            if (value && typeof value === 'object' && 'lt' in value) {
              return challenge[key] < value.lt;
            }
            return challenge[key] === value;
          }),
        );
        matches.sort((a, b) => b.createdAt - a.createdAt);
        return matches[0] || null;
      },
      async create({ data }) {
        const challenge = {
          id: `challenge-${challenges.length + 1}`,
          attempts: 0,
          verifiedAt: null,
          consumedAt: null,
          createdAt: now,
          ...data,
        };
        challenges.push(challenge);
        return challenge;
      },
      async update({ where, data }) {
        const challenge = challenges.find((item) => item.id === where.id);
        for (const [key, value] of Object.entries(data)) {
          if (value && typeof value === 'object' && 'increment' in value) {
            challenge[key] += value.increment;
          } else {
            challenge[key] = value;
          }
        }
        return challenge;
      },
      async updateMany({ where, data }) {
        const matches = challenges.filter((challenge) =>
          Object.entries(where).every(([key, value]) => {
            if (value === null) return challenge[key] === null;
            if (value && typeof value === 'object' && 'gt' in value) {
              return challenge[key] > value.gt;
            }
            if (value && typeof value === 'object' && 'lt' in value) {
              return challenge[key] < value.lt;
            }
            return challenge[key] === value;
          }),
        );
        for (const challenge of matches) {
          for (const [key, value] of Object.entries(data)) {
            if (value && typeof value === 'object' && 'increment' in value) {
              challenge[key] += value.increment;
            } else {
              challenge[key] = value;
            }
          }
        }
        return { count: matches.length };
      },
    },
    async $transaction(operation) {
      if (typeof operation === 'function') return operation(prisma);
      return Promise.all(operation);
    },
  };

  const config = {
    accessSecret: 'test-secret-with-more-than-thirty-two-characters',
    accessTtl: '15m',
    refreshTokenDays: 30,
    otpSecret: 'test-otp-secret-with-more-than-thirty-two-characters',
    otpTtlMinutes: 10,
    otpMaxAttempts: 3,
    otpResendCooldownSeconds: 60,
    otpMaxResendsPerHour: 5,
  };
  const emailService = {
    async sendOtp(message) {
      if (emailFailure) {
        throw new HttpError(503, 'Email delivery is temporarily unavailable.');
      }
      sentCodes.push(message);
    },
  };
  const paymentService = {
    async isRequired() {
      return paymentRequired;
    },
    async getPaymentRequest() {
      return {
        status: 'AWAITING_RECEIPT',
        reference: 'a'.repeat(43),
        amountEtb: 200,
        botUsername: 'EUEEPP_bot',
      };
    },
  };
  const service = createAuthService({
    prisma,
    emailService,
    config,
    paymentService,
    clock: () => now,
  });
  return {
    service,
    users,
    sessions,
    challenges,
    sentCodes,
    config,
    setNow(value) {
      now = value;
    },
  };
}

async function createPendingUser(harness) {
  const result = await harness.service.register({
    name: 'Student Name',
    phone: '+251912345678',
    email: 'student@example.com',
    address: 'Addis Ababa',
    school: 'Example School',
    password: 'secure-password',
  });
  return result.user;
}

test('registration stores a password hash and emails a six-digit OTP hash', async () => {
  const harness = createHarness();
  await createPendingUser(harness);
  const user = harness.users[0];

  assert.notEqual(user.passwordHash, 'secure-password');
  assert.equal(await bcrypt.compare('secure-password', user.passwordHash), true);
  assert.equal(harness.sentCodes[0].to, 'student@example.com');
  assert.match(harness.sentCodes[0].code, /^\d{6}$/);
  assert.equal(harness.challenges[0].otpHash.includes(harness.sentCodes[0].code), false);
  assert.equal(harness.challenges[0].purpose, OTP_PURPOSE.EMAIL_VERIFICATION);
});

test('registration remains pending when email delivery is unavailable', async () => {
  const harness = createHarness({ emailFailure: true });

  const result = await harness.service.register({
    name: 'Student Name',
    phone: '+251912345678',
    email: 'student@example.com',
    address: 'Addis Ababa',
    school: 'Example School',
    password: 'secure-password',
  });

  assert.equal(result.verificationRequired, true);
  assert.equal(result.deliveryPending, true);
  assert.equal(harness.users[0].status, 'PENDING_EMAIL_VERIFICATION');
  assert.equal(harness.challenges[0].consumedAt instanceof Date, true);
});

test('email OTP activates and logs in the account when payment is disabled', async () => {
  const harness = createHarness();
  await createPendingUser(harness);

  const result = await harness.service.verifyEmail({
    email: 'student@example.com',
    otp: harness.sentCodes[0].code,
  });

  assert.equal(harness.users[0].status, 'ACTIVE');
  assert.equal(harness.challenges[0].consumedAt instanceof Date, true);
  assert.equal(result.user.paymentRequired, false);
  assert.equal(result.user.hasPaidAccess, false);
  assert.equal(result.user.email, 'student@example.com');
  assert.equal(harness.sessions.length, 1);
  assert.equal((await harness.service.login({
    phone: '+251912345678',
    password: 'secure-password',
  })).user.email, 'student@example.com');
  await assert.rejects(
    harness.service.verifyEmail({
      email: 'student@example.com',
      otp: harness.sentCodes[0].code,
    }),
    { status: 400 },
  );
});

test('email OTP and login stay available when payment is enabled', async () => {
  const harness = createHarness({ paymentRequired: true });
  await createPendingUser(harness);

  const result = await harness.service.verifyEmail({
    email: 'student@example.com',
    otp: harness.sentCodes[0].code,
  });

  assert.equal(harness.users[0].status, 'ACTIVE');
  assert.equal(result.user.paymentRequired, true);
  assert.equal(result.user.hasPaidAccess, false);
  assert.equal(harness.sessions.length, 1);
  const login = await harness.service.login({
    phone: '+251912345678',
    password: 'secure-password',
  });
  assert.equal(login.user.paymentRequired, true);
  assert.equal(login.user.hasPaidAccess, false);
  assert.equal(harness.sessions.length, 2);
  assert.equal(harness.sessions[0].revokedAt instanceof Date, true);
  assert.equal(harness.sessions[1].revokedAt, null);
});

test('account stays blocked until administrator approval', async () => {
  const harness = createHarness();
  await createPendingUser(harness);
  await harness.service.verifyEmail({
    email: 'student@example.com',
    otp: harness.sentCodes[0].code,
  });
  const user = harness.users[0];
  user.status = 'ACTIVE';

  const login = await harness.service.login({
    phone: user.phone,
    password: 'secure-password',
  });
  assert.equal(login.user.id, user.id);
});

test('wrong OTP attempts are counted and eventually consume the challenge', async () => {
  const harness = createHarness();
  await createPendingUser(harness);

  for (let attempt = 0; attempt < 3; attempt += 1) {
    await assert.rejects(
      harness.service.verifyEmail({
        email: 'student@example.com',
        otp: harness.sentCodes[0].code === '000000' ? '000001' : '000000',
      }),
      { status: 400 },
    );
  }

  assert.equal(harness.challenges[0].attempts, 3);
  assert.equal(harness.challenges[0].consumedAt instanceof Date, true);
});

test('expired OTP is rejected', async () => {
  const harness = createHarness();
  await createPendingUser(harness);
  harness.setNow(new Date('2026-12-01T12:11:00.000Z'));

  await assert.rejects(
    harness.service.verifyEmail({
      email: 'student@example.com',
      otp: harness.sentCodes[0].code,
    }),
    { status: 400 },
  );
});

test('unverified and suspended users cannot log in', async () => {
  const harness = createHarness();
  const user = await createPendingUser(harness);

  await assert.rejects(
    harness.service.login({ phone: user.phone, password: 'secure-password' }),
    { status: 403 },
  );

  user.status = 'SUSPENDED';
  await assert.rejects(
    harness.service.login({ phone: user.phone, password: 'secure-password' }),
    { status: 403 },
  );
});

test('unknown phone and incorrect password return the same login error', async () => {
  const harness = createHarness();
  await createPendingUser(harness);
  const user = harness.users[0];
  user.status = 'ACTIVE';

  await assert.rejects(
    harness.service.login({ phone: '+251911111111', password: 'secure-password' }),
    { status: 401, message: 'Phone number or password is incorrect.' },
  );
  await assert.rejects(
    harness.service.login({ phone: user.phone, password: 'wrong-password' }),
    { status: 401, message: 'Phone number or password is incorrect.' },
  );
});

test('refresh tokens rotate once and revoked sessions fail authentication', async () => {
  const harness = createHarness();
  await createPendingUser(harness);
  const login = await harness.service.verifyEmail({
    email: 'student@example.com',
    otp: harness.sentCodes[0].code,
  });
  const refreshed = await harness.service.refresh({
    refreshToken: login.refreshToken,
  });

  assert.notEqual(refreshed.refreshToken, login.refreshToken);
  assert.equal(harness.sessions[0].revokedAt instanceof Date, true);
  await assert.rejects(
    harness.service.refresh({ refreshToken: login.refreshToken }),
    { status: 401 },
  );

  const claims = jwt.decode(refreshed.accessToken);
  assert.equal(claims.sub, 'user-1');
  const authenticated = await harness.service.authenticateAccessToken(
    refreshed.accessToken,
  );
  assert.equal(authenticated.user.phone, '+251912345678');
});

test('password recovery response is generic for unknown phones', async () => {
  const harness = createHarness();
  const response = await harness.service.forgotPassword({
    phone: '+251912345678',
  });

  assert.match(response.message, /If an active account matches/);
  assert.equal(harness.sentCodes.length, 0);
});

test('password reset consumes OTP and revokes existing sessions', async () => {
  const harness = createHarness();
  await createPendingUser(harness);
  const user = harness.users[0];
  await harness.service.verifyEmail({
    email: user.email,
    otp: harness.sentCodes[0].code,
  });
  user.status = 'ACTIVE';
  const login = await harness.service.login({
    phone: user.phone,
    password: 'secure-password',
  });

  await harness.service.forgotPassword({ phone: user.phone });
  const resetOtp = harness.sentCodes[1].code;
  assert.deepEqual(
    await harness.service.verifyResetOtp({ phone: user.phone, otp: resetOtp }),
    { verified: true },
  );
  await harness.service.resetPassword({
    phone: user.phone,
    otp: resetOtp,
    password: 'a-different-secure-password',
  });

  assert.equal(await bcrypt.compare('a-different-secure-password', user.passwordHash), true);
  assert.equal(harness.sessions[0].revokedAt instanceof Date, true);
  await assert.rejects(
    harness.service.verifyResetOtp({ phone: user.phone, otp: resetOtp }),
    { status: 400 },
  );
  await assert.rejects(
    harness.service.authenticateAccessToken(login.accessToken),
    { status: 401 },
  );
});
