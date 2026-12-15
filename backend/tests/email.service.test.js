const test = require('node:test');
const assert = require('node:assert/strict');
const { createEmailService } = require('../src/services/email.service');

test('sends OTP emails using the configured display-name sender', async () => {
  const sent = [];
  const emailService = createEmailService(
    {
      smtp: {
        host: 'smtp.example.com',
        port: 587,
        secure: false,
        user: 'mailbox@example.com',
        password: 'test-password',
        from: 'EUEE Examination Platform <mailbox@example.com>',
      },
    },
    {
      async sendMail(message) {
        sent.push(message);
      },
    },
  );

  await emailService.sendOtp({
    to: 'student@example.com',
    code: '123456',
    purpose: 'EMAIL_VERIFICATION',
    expiresInMinutes: 10,
  });

  assert.equal(
    sent[0].from,
    'EUEE Examination Platform <mailbox@example.com>',
  );
  assert.equal(sent[0].to, 'student@example.com');
});
