const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const { createPaymentService } = require('../src/services/payment.service');

function createHarness({ verifyEt = {}, fetchImpl } = {}) {
  const users = [
    { id: 'student-1', status: 'PENDING_PAYMENT', hasPaidAccess: false },
    { id: 'student-2', status: 'ACTIVE', hasPaidAccess: false },
  ];
  const receipts = [];
  const settings = new Map();
  const matches = (record, where) => Object.entries(where).every(([key, value]) => {
    if (value && typeof value === 'object' && 'in' in value) {
      return value.in.includes(record[key]);
    }
    return record[key] === value;
  });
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
    user: {
      async updateMany({ where, data }) {
        const found = users.filter((user) => matches(user, where));
        found.forEach((user) => Object.assign(user, data));
        return { count: found.length };
      },
    },
    paymentReceipt: {
      async findFirst({ where, include }) {
        const receipt = receipts.find((item) => matches(item, where));
        if (!receipt) return null;
        return include?.user
          ? {
              ...receipt,
              user: users.find((user) => user.id === receipt.userId),
            }
          : receipt;
      },
      async findUnique({ where, include }) {
        const receipt = receipts.find((item) => matches(item, where));
        if (!receipt) return null;
        return include?.user
          ? {
              ...receipt,
              user: users.find((user) => user.id === receipt.userId),
            }
          : receipt;
      },
      async create({ data }) {
        const receipt = {
          createdAt: new Date('2026-12-01T12:00:00.000Z'),
          updatedAt: new Date('2026-12-01T12:00:00.000Z'),
          ...data,
        };
        receipts.push(receipt);
        return receipt;
      },
      async updateMany({ where, data }) {
        const found = receipts.filter((receipt) => matches(receipt, where));
        found.forEach((receipt) => Object.assign(receipt, data));
        return { count: found.length };
      },
      async findMany({ where, include }) {
        return receipts
          .filter((receipt) => matches(receipt, where))
          .map((receipt) => ({
            ...receipt,
            ...(include?.user
              ? { user: users.find((user) => user.id === receipt.userId) }
              : {}),
          }));
      },
    },
    async $transaction(operation) {
      return operation(prisma);
    },
  };
  const paymentService = createPaymentService({
    prisma,
    secret: 'test-secret-with-more-than-thirty-two-characters',
    botUsername: 'EUEEPP_bot',
    verifyEt,
    fetchImpl,
    clock: () => new Date('2026-12-01T12:00:00.000Z'),
  });
  return { paymentService, users, receipts, settings };
}

test('payment requirement defaults off and disabling it activates waiting users', async () => {
  const { paymentService, users, receipts } = createHarness();
  receipts.push({
    id: 'receipt-1',
    userId: 'student-1',
    status: 'PENDING_REVIEW',
  });
  assert.deepEqual(await paymentService.getSettings(), {
    paymentRequired: false,
  });

  await paymentService.setRequired(true);
  await paymentService.setRequired(false);

  assert.equal(users[0].status, 'ACTIVE');
  assert.equal(users[0].hasPaidAccess, false);
  assert.equal(users[1].status, 'ACTIVE');
  assert.equal(receipts[0].status, 'CANCELLED');
  assert.deepEqual(await paymentService.getSettings(), {
    paymentRequired: false,
  });
});

test('payment references are stable for a receipt and stored only as hashes', async () => {
  const { paymentService, receipts } = createHarness();
  await paymentService.setRequired(true);

  const first = await paymentService.getPaymentRequest('student-1');
  const second = await paymentService.getPaymentRequest('student-1');

  assert.equal(first.status, 'AWAITING_RECEIPT');
  assert.equal(first.amountEtb, 200);
  assert.equal(first.botUsername, 'EUEEPP_bot');
  assert.equal(first.reference, second.reference);
  assert.equal(receipts[0].referenceHash.length, 64);
  assert.notEqual(receipts[0].referenceHash, first.reference);
  assert.equal(await paymentService.beginSubmission(first.reference), true);
  assert.equal(await paymentService.beginSubmission('invalid'), false);
});

test('receipt submission and approval activate the matching student', async () => {
  const { paymentService, users, receipts } = createHarness();
  await paymentService.setRequired(true);
  const { reference } = await paymentService.getPaymentRequest('student-1');

  const submitted = await paymentService.submitReceipt({
    reference,
    telegramUserId: '9000',
    telegramFileId: 'telegram-file-id',
    telegramFileUniqueId: 'telegram-file-unique-id',
    telegramFileType: 'photo',
  });
  const review = await paymentService.reviewReceipt(receipts[0].id, {
    approved: true,
    reviewedByTelegramId: '7001',
  });

  assert.deepEqual(submitted, { id: receipts[0].id });
  assert.equal(receipts[0].status, 'APPROVED');
  assert.equal(receipts[0].reviewedByTelegramId, '7001');
  assert.equal(users[0].status, 'ACTIVE');
  assert.equal(users[0].hasPaidAccess, true);
  assert.equal(review.userId, 'student-1');
  assert.equal(review.telegramUserId, '9000');
  assert.deepEqual(await paymentService.getReceiptStatus(receipts[0].id), {
    status: 'APPROVED',
    manuallyApproved: true,
  });
});

test('submits bank receipts with settlement account and idempotency key', async () => {
  let request;
  const { paymentService, receipts } = createHarness({
    verifyEt: {
      apiKey: 'server-only-key',
      webhookSecret: 'whsec-test-secret',
    },
    fetchImpl: async (url, options) => {
      request = { url, options };
      return {
        status: 202,
        async json() {
          return {
            success: true,
            requestId: 'verify-request-1',
            verification: { processingStatus: 'queued' },
          };
        },
      };
    },
  });
  await paymentService.setRequired(true);

  const payment = await paymentService.submitVerification({
    userId: 'student-1',
    bank: 'telebirr',
    reference: 'TEL123456789',
  });

  assert.equal(request.url, 'https://verify.et/api/verify');
  assert.equal(request.options.headers['x-api-key'], 'server-only-key');
  assert.match(request.options.headers['Idempotency-Key'], /^eueep-/);
  assert.deepEqual(JSON.parse(request.options.body), {
    bank: 'telebirr',
    settlementAccount: '0974268517',
    transactionNumber: 'TEL123456789',
  });
  assert.equal(payment.status, 'VERIFYING');
  assert.equal(receipts[0].verifyEtRequestId, 'verify-request-1');
  assert.equal(receipts[0].verificationReference, undefined);
  assert.equal(receipts[0].verificationTransactionHash.length, 64);
});

test('admins can submit screenshot-linked receipts to Verify.et', async () => {
  let request;
  const { paymentService, receipts } = createHarness({
    verifyEt: {
      apiKey: 'server-only-key',
      webhookSecret: 'whsec-test-secret',
    },
    fetchImpl: async (url, options) => {
      request = { url, options };
      return {
        status: 202,
        async json() {
          return {
            requestId: 'admin-verify-request',
            verification: { processingStatus: 'queued' },
          };
        },
      };
    },
  });
  await paymentService.setRequired(true);
  const { reference } = await paymentService.getPaymentRequest('student-1');
  const submitted = await paymentService.submitReceipt({
    reference,
    telegramUserId: '9000',
    telegramFileId: 'telegram-payment-screenshot',
    telegramFileUniqueId: 'screenshot-unique-id',
    telegramFileType: 'photo',
  });

  const result = await paymentService.submitAdminVerification({
    receiptId: submitted.id,
    bank: 'cbe',
    reference: 'CBE-TRANSACTION-123',
  });

  assert.equal(request.url, 'https://verify.et/api/verify');
  assert.deepEqual(JSON.parse(request.options.body), {
    bank: 'cbe',
    settlementAccount: '1000351603977',
    reference: 'CBE-TRANSACTION-123',
  });
  assert.deepEqual(result, {
    status: 'VERIFYING',
    manuallyApproved: false,
  });
  assert.equal(receipts[0].status, 'VERIFYING');
  assert.equal(receipts[0].telegramFileId, 'telegram-payment-screenshot');
  assert.deepEqual(await paymentService.getReceiptStatus(submitted.id), {
    status: 'VERIFYING',
    manuallyApproved: false,
  });
});

test('signed Verify.et webhook unlocks access once and rejects replay', async () => {
  const webhookSecret = 'whsec-test-secret';
  const { paymentService, users, receipts } = createHarness({
    verifyEt: {
      apiKey: 'server-only-key',
      webhookSecret,
    },
    fetchImpl: async () => ({
      status: 202,
      async json() {
        return {
          requestId: 'verify-request-2',
          verification: { processingStatus: 'queued' },
        };
      },
    }),
  });
  await paymentService.setRequired(true);
  await paymentService.submitVerification({
    userId: 'student-1',
    bank: 'cbe',
    reference: 'CBE123456789',
  });
  receipts[0].telegramUserId = '9000';

  const rawBody = Buffer.from(JSON.stringify({
    id: 'event-1',
    event: 'verification.completed',
    requestId: 'verify-request-2',
    data: {
      processingStatus: 'completed',
      status: 'success',
      verified: true,
      amount: '200',
      currency: 'ETB',
      settlementAccountMatch: { matched: true },
    },
  }));
  const timestamp = '2026-12-01T12:00:00.000Z';
  const signature = crypto
    .createHmac('sha256', webhookSecret)
    .update(`${timestamp}.${rawBody.toString('utf8')}`)
    .digest('hex');
  const webhook = {
    rawBody,
    timestamp,
    signature: `sha256=${signature}`,
  };

  const approval = await paymentService.handleVerifyEtWebhook(webhook);
  const replay = await paymentService.handleVerifyEtWebhook(webhook);

  assert.deepEqual(approval, { approved: true, telegramUserId: '9000' });
  assert.equal(replay, false);
  assert.equal(receipts[0].status, 'APPROVED');
  assert.equal(users[0].status, 'ACTIVE');
  assert.equal(users[0].hasPaidAccess, true);
});

test('does not unlock access when amount or settlement account does not match', async () => {
  const { paymentService, users, receipts } = createHarness({
    verifyEt: {
      apiKey: 'server-only-key',
      webhookSecret: 'whsec-test-secret',
    },
    fetchImpl: async () => ({
      status: 200,
      async json() {
        return {
          requestId: 'verify-request-3',
          verification: { processingStatus: 'completed' },
          data: [{
            status: 'success',
            verified: true,
            amount: '199',
            currency: 'ETB',
            settlementAccountMatch: { matched: true },
          }],
        };
      },
    }),
  });
  await paymentService.setRequired(true);

  const payment = await paymentService.submitVerification({
    userId: 'student-1',
    bank: 'cbe',
    reference: 'CBE123456789',
  });

  assert.equal(payment.status, 'AWAITING_RECEIPT');
  assert.match(payment.verificationMessage, /expected amount and destination/);
  assert.equal(receipts[0].status, 'AWAITING_RECEIPT');
  assert.equal(users[0].hasPaidAccess, false);
});

test('does not unlock access when Verify.et cannot match the receiving account', async () => {
  const { paymentService, users, receipts } = createHarness({
    verifyEt: {
      apiKey: 'server-only-key',
      webhookSecret: 'whsec-test-secret',
    },
    fetchImpl: async () => ({
      status: 200,
      async json() {
        return {
          requestId: 'verify-request-4',
          verification: { processingStatus: 'completed' },
          data: [{
            status: 'success',
            verified: true,
            amount: '200',
            currency: 'ETB',
            settlementAccountMatch: { matched: false },
          }],
        };
      },
    }),
  });
  await paymentService.setRequired(true);

  const payment = await paymentService.submitVerification({
    userId: 'student-1',
    bank: 'telebirr',
    reference: 'TEL987654321',
  });

  assert.equal(payment.status, 'AWAITING_RECEIPT');
  assert.equal(receipts[0].status, 'AWAITING_RECEIPT');
  assert.equal(users[0].hasPaidAccess, false);
});

test('rejects invalid and stale Verify.et webhook signatures', async () => {
  const { paymentService } = createHarness({
    verifyEt: {
      apiKey: 'server-only-key',
      webhookSecret: 'whsec-test-secret',
    },
  });
  const rawBody = Buffer.from('{"event":"webhook.test"}');

  await assert.rejects(
    paymentService.handleVerifyEtWebhook({
      rawBody,
      timestamp: '2026-12-01T12:00:00.000Z',
      signature: 'sha256=' + '0'.repeat(64),
    }),
    /Invalid Verify.et webhook signature/,
  );
  await assert.rejects(
    paymentService.handleVerifyEtWebhook({
      rawBody,
      timestamp: '2026-11-30T12:00:00.000Z',
      signature: 'sha256=' + '0'.repeat(64),
    }),
    /Invalid Verify.et webhook signature/,
  );
});
