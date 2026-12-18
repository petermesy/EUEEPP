const test = require('node:test');
const assert = require('node:assert/strict');
const request = require('supertest');
const { createApp } = require('../src/app');

function createTestApp({ paymentService, notifyPaymentApproved }) {
  return createApp({
    authService: {
      async authenticateAccessToken() {
        return {
          user: {
            id: 'student-1',
            hasPaidAccess: false,
          },
        };
      },
    },
    paymentService,
    notifyPaymentApproved,
  });
}

test('authenticated student can submit a CBE receipt for verification', async () => {
  let submitted;
  const app = createTestApp({
    paymentService: {
      async isRequired() {
        return true;
      },
      async submitVerification(input) {
        submitted = input;
        return {
          status: 'VERIFYING',
          reference: null,
          amountEtb: 200,
          botUsername: 'EUEEPP_bot',
        };
      },
    },
  });

  const response = await request(app)
    .post('/api/v1/auth/payment-verification')
    .set('Authorization', 'Bearer valid-access')
    .send({ bank: 'cbe', reference: 'CBE123456789' });

  assert.equal(response.status, 200);
  assert.equal(response.body.data.payment.status, 'VERIFYING');
  assert.deepEqual(submitted, {
    userId: 'student-1',
    bank: 'cbe',
    reference: 'CBE123456789',
  });
});

test('payment verification route rejects unsupported banks before calling service', async () => {
  let called = false;
  const app = createTestApp({
    paymentService: {
      async isRequired() {
        return true;
      },
      async submitVerification() {
        called = true;
      },
    },
  });

  const response = await request(app)
    .post('/api/v1/auth/payment-verification')
    .set('Authorization', 'Bearer valid-access')
    .send({ bank: 'unsupported', reference: 'ABC123456' });

  assert.equal(response.status, 400);
  assert.equal(called, false);
});

test('Verify.et webhook route preserves the raw body and acknowledges delivery', async () => {
  let webhook;
  const app = createTestApp({
    paymentService: {
      async handleVerifyEtWebhook(input) {
        webhook = input;
      },
    },
  });
  const payload = {
    event: 'webhook.test',
    id: 'event-1',
  };

  const response = await request(app)
    .post('/api/v1/webhooks/verify-et')
    .set('Content-Type', 'application/json')
    .set('X-Webhook-Timestamp', '2026-12-01T12:00:00.000Z')
    .set('X-Webhook-Signature', 'sha256=abc')
    .set('X-Webhook-Test', 'true')
    .send(payload);

  assert.equal(response.status, 204);
  assert.ok(Buffer.isBuffer(webhook.rawBody));
  assert.deepEqual(JSON.parse(webhook.rawBody.toString()), payload);
  assert.equal(webhook.isTest, true);
});

test('approved Verify.et webhooks notify the linked student', async () => {
  const notifications = [];
  const app = createTestApp({
    paymentService: {
      async handleVerifyEtWebhook() {
        return { approved: true, telegramUserId: '9000' };
      },
    },
    async notifyPaymentApproved(telegramUserId, options) {
      notifications.push([telegramUserId, options]);
    },
  });

  const response = await request(app)
    .post('/api/v1/webhooks/verify-et')
    .set('Content-Type', 'application/json')
    .send({ event: 'verification.completed' });

  assert.equal(response.status, 204);
  assert.deepEqual(notifications, [['9000', { verified: true }]]);
});

test('Verify.et webhook route returns a signature error status', async () => {
  const app = createTestApp({
    paymentService: {
      async handleVerifyEtWebhook() {
        const error = new Error('Invalid Verify.et webhook signature.');
        error.status = 401;
        throw error;
      },
    },
  });

  const response = await request(app)
    .post('/api/v1/webhooks/verify-et')
    .set('Content-Type', 'application/json')
    .send({ event: 'webhook.test' });

  assert.equal(response.status, 401);
});
