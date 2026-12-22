const test = require('node:test');
const assert = require('node:assert/strict');
const {
  createGuestAccessService,
  DEFAULT_GUEST_ACCESS_SETTINGS,
} = require('../src/services/guest-access.service');

function createHarness() {
  const settings = new Map();
  const usage = new Map();
  const keyFor = ({ identityHash_usageDate: key }) =>
    `${key.identityHash}:${key.usageDate.toISOString()}`;
  const prisma = {
    appSetting: {
      async findUnique({ where }) {
        return settings.get(where.key) || null;
      },
      async upsert({ where, update, create }) {
        const setting = settings.get(where.key) || create;
        Object.assign(setting, update);
        settings.set(where.key, setting);
        return setting;
      },
    },
    guestUsage: {
      async upsert({ where, create }) {
        const key = keyFor(where);
        if (!usage.has(key)) usage.set(key, { ...create, aiQuestions: 0, sampleExercises: 0 });
      },
      async updateMany({ where, data }) {
        const key = keyFor({
          identityHash_usageDate: {
            identityHash: where.identityHash,
            usageDate: where.usageDate,
          },
        });
        const record = usage.get(key);
        const [feature] = Object.keys(data);
        if (!record || record[feature] >= where[feature].lt) {
          return { count: 0 };
        }
        record[feature] += data[feature].increment;
        return { count: 1 };
      },
      async findUnique({ where }) {
        return usage.get(keyFor(where)) || null;
      },
    },
  };
  return {
    service: createGuestAccessService({
      prisma,
      clock: () => new Date('2026-12-14T12:30:00.000Z'),
    }),
    usage,
  };
}

test('enforces guest daily limits using a hashed installation identity', async () => {
  const { service, usage } = createHarness();
  const installationId = '123e4567-e89b-42d3-a456-426614174000';

  assert.deepEqual(await service.getSettings(), DEFAULT_GUEST_ACCESS_SETTINGS);
  const first = await service.consumeAiQuestion(installationId);
  assert.deepEqual(
    { used: first.used, limit: first.limit, remaining: first.remaining },
    { used: 1, limit: 3, remaining: 2 },
  );
  await service.consumeAiQuestion(installationId);
  await service.consumeAiQuestion(installationId);

  await assert.rejects(
    service.consumeAiQuestion(installationId),
    (error) =>
      error.status === 429 &&
      error.details.code === 'GUEST_DAILY_LIMIT' &&
      error.details.feature === 'ai_tutor',
  );
  const [record] = usage.values();
  assert.match(record.identityHash, /^[a-f0-9]{64}$/);
  assert.notEqual(record.identityHash, installationId);
});

test('validates admin limits and keeps account access separate from guest toggle', async () => {
  const { service } = createHarness();

  await assert.rejects(
    service.setSettings({
      ...DEFAULT_GUEST_ACCESS_SETTINGS,
      aiQuestionsPerDay: 51,
    }),
    { status: 400 },
  );
  await service.setSettings({
    ...DEFAULT_GUEST_ACCESS_SETTINGS,
    enabled: false,
  });

  await assert.rejects(
    service.consumeSampleExercise('123e4567-e89b-42d3-a456-426614174000'),
    { status: 403 },
  );
  const accountUsage = await service.consumeAccountSampleExercise('account-1');
  assert.equal(accountUsage.used, 1);
});

test('allows exactly three practice attempts per day for free accounts', async () => {
  const { service } = createHarness();

  const attempts = [];
  for (let attempt = 0; attempt < 3; attempt += 1) {
    attempts.push(await service.consumeAccountSampleExercise('account-1'));
  }

  assert.deepEqual(attempts.map(({ remaining }) => remaining), [2, 1, 0]);
  assert.equal(attempts.at(-1).limit, 3);
  await assert.rejects(
    service.consumeAccountSampleExercise('account-1'),
    (error) =>
      error.status === 429 &&
      error.details.code === 'PAID_ACCESS_LIMIT' &&
      error.details.dailyLimit === 3,
  );
});
