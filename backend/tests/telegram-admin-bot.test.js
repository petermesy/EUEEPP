const test = require('node:test');
const assert = require('node:assert/strict');
const { mkdtemp, rm, writeFile } = require('node:fs/promises');
const os = require('node:os');
const path = require('node:path');
const { createTelegramAdminBot } = require('../src/services/telegram-admin-bot');

function message({
  fromId = 7001,
  chatType = 'private',
  text,
  document,
  photo,
} = {}) {
  return {
    message: {
      from: { id: fromId },
      chat: { id: fromId, type: chatType },
      ...(text ? { text } : {}),
      ...(document ? { document } : {}),
      ...(photo ? { photo } : {}),
    },
  };
}

function createHarness(overrides = {}) {
  const replies = [];
  const calls = [];
  const adminService = {
    async listPendingUsers() {
      calls.push(['listPendingUsers']);
      return [];
    },
    async approveUser(id) {
      calls.push(['approveUser', id]);
      return true;
    },
    async uploadMaterial(input) {
      calls.push(['uploadMaterial', input]);
      return { title: input.title };
    },
    ...overrides.adminService,
  };
  const fetchImpl = overrides.fetchImpl || (async (_url, options) => {
    const body = JSON.parse(options.body);
    calls.push([body]);
    replies.push(body.text);
    return { ok: true, async json() { return { ok: true, result: [] }; } };
  });
  const bot = createTelegramAdminBot({
    config: {
      token: 'test-token',
      adminIds: new Set(['7001']),
      apiBaseUrl: overrides.apiBaseUrl,
      apiFilesDirectory: overrides.apiFilesDirectory,
    },
    adminService,
    paymentService: overrides.paymentService,
    fetchImpl,
    logger: overrides.logger || { error() {} },
  });
  return { bot, calls, replies };
}

test('ignores messages from non-admins and group chats', async () => {
  const paymentCalls = [];
  const { bot, calls } = createHarness({
    paymentService: {
      async setRequired(required) {
        paymentCalls.push(required);
      },
    },
  });

  await bot.handleUpdate(message({ fromId: 9000, text: '/pending' }));
  await bot.handleUpdate(message({ fromId: 9000, text: '/payment_off' }));
  await bot.handleUpdate(message({ chatType: 'group', text: '/pending' }));

  assert.deepEqual(calls, []);
  assert.deepEqual(paymentCalls, []);
});

test('students can submit a receipt through a payment start link', async () => {
  const paymentCalls = [];
  const reference = 'a'.repeat(43);
  const { bot, calls, replies } = createHarness({
    paymentService: {
      async beginSubmission(value) {
        paymentCalls.push(['beginSubmission', value]);
        return true;
      },
      async submitReceipt(input) {
        paymentCalls.push(['submitReceipt', input]);
        return { id: '123e4567-e89b-12d3-a456-426614174000' };
      },
    },
  });

  await bot.handleUpdate(message({ fromId: 9000, text: `/start ${reference}` }));
  await bot.handleUpdate(message({
    fromId: 9000,
    photo: [
      {
        file_id: 'telegram-photo-small',
        file_unique_id: 'telegram-photo-small-unique',
        file_size: 100,
      },
      {
        file_id: 'telegram-file-id',
        file_unique_id: 'telegram-unique-id',
        file_size: 1024,
      },
    ],
  }));

  assert.deepEqual(paymentCalls[0], ['beginSubmission', reference]);
  assert.deepEqual(paymentCalls[1], [
    'submitReceipt',
    {
      reference,
      telegramUserId: '9000',
      telegramFileId: 'telegram-file-id',
      telegramFileUniqueId: 'telegram-unique-id',
      telegramFileType: 'photo',
      originalFileName: undefined,
    },
  ]);
  assert.match(replies[0], /200 ETB/);
  assert.match(replies[0], /1,000\+ EUEE questions/);
  assert.match(replies[0], /send a clear screenshot .* here/i);
  assert.ok(replies.some((text) => /Payment screenshot received and saved/.test(text)));
  const adminNotification = calls
    .map(([body]) => body)
    .find((body) =>
      String(body.chat_id) === '7001' && body.photo === 'telegram-file-id',
    );
  assert.ok(adminNotification);
  assert.match(adminNotification.caption, /Receipt ID: 123e4567-e89b-12d3-a456-426614174000/);
  assert.match(adminNotification.caption, /\/approve_payment 123e4567-e89b-12d3-a456-426614174000/);
});

test('students without a linked payment request get payment instructions and the linking steps', async () => {
  const { bot, replies } = createHarness();

  await bot.handleUpdate(message({ fromId: 9000, text: '/start' }));

  assert.match(replies[0], /CBE: 1000351603977/);
  assert.match(replies[0], /Telebirr: 0974268517/);
  assert.match(replies[0], /sign in to EUEE Prep/i);
  assert.match(replies[0], /confirmation/i);
});

test('routes payment review commands to the payment service', async () => {
  const paymentCalls = [];
  const { bot, replies } = createHarness({
    paymentService: {
      async listPendingReceipts() {
        paymentCalls.push(['listPendingReceipts']);
        return [];
      },
    },
  });

  await bot.handleUpdate(message({ text: '/pending_payments' }));

  assert.deepEqual(paymentCalls, [['listPendingReceipts']]);
  assert.match(replies[0], /no payment receipts/i);
});

test('admins can start Verify.et checks from the bot command', async () => {
  const calls = [];
  let manuallyApproved = false;
  const { bot, replies } = createHarness({
    paymentService: {
      async submitAdminVerification(input) {
        calls.push(['submitAdminVerification', input]);
        return { status: 'VERIFYING' };
      },
      async getReceiptStatus(receiptId) {
        calls.push(['getReceiptStatus', receiptId]);
        return { status: 'APPROVED', manuallyApproved };
      },
    },
  });
  const receiptId = '123e4567-e89b-12d3-a456-426614174000';

  await bot.handleUpdate(message({
    text: `/verify_payment ${receiptId} CBE CBE-TRANSACTION-123`,
  }));
  await bot.handleUpdate(message({ text: `/payment_check ${receiptId}` }));
  manuallyApproved = true;
  await bot.handleUpdate(message({ text: `/payment_check ${receiptId}` }));

  assert.deepEqual(calls, [
    [
      'submitAdminVerification',
      {
        receiptId,
        bank: 'cbe',
        reference: 'CBE-TRANSACTION-123',
      },
    ],
    ['getReceiptStatus', receiptId],
    ['getReceiptStatus', receiptId],
  ]);
  assert.match(replies[0], /submitted to Verify\.et/);
  assert.match(replies[1], /Verify\.et confirmed/);
  assert.match(replies.at(-1), /manually approved this screenshot/i);
  assert.match(replies.at(-1), /Verify\.et is not required/);
});

test('admins can immediately notify a student when Verify.et approves their payment', async () => {
  const { bot, calls, replies } = createHarness({
    paymentService: {
      async submitAdminVerification() {
        return { status: 'APPROVED', telegramUserId: '9000' };
      },
    },
  });
  const receiptId = '123e4567-e89b-12d3-a456-426614174000';

  await bot.handleUpdate(message({
    text: `/verify_payment ${receiptId} CBE CBE-TRANSACTION-123`,
  }));

  const studentNotification = calls
    .map(([body]) => body)
    .find((body) => String(body.chat_id) === '9000');
  assert.match(studentNotification.text, /Payment verified successfully/);
  assert.match(replies.at(-1), /Verify\.et confirmed the payment/);
});

test('admins can activate an account after checking its screenshot', async () => {
  const reviews = [];
  const { bot, replies } = createHarness({
    paymentService: {
      async reviewReceipt(receiptId, input) {
        reviews.push(['reviewReceipt', receiptId, input]);
        return { telegramUserId: '9000' };
      },
    },
  });
  const receiptId = '123e4567-e89b-12d3-a456-426614174000';

  await bot.handleUpdate(message({ text: `/approve_payment ${receiptId}` }));

  assert.deepEqual(reviews, [
    ['reviewReceipt', receiptId, {
      approved: true,
      reviewedByTelegramId: '7001',
    }],
  ]);
  assert.match(replies[0], /Payment approved\. Full access has been unlocked/);
  assert.match(replies[1], /screenshot was reviewed and approved/i);
  assert.match(replies[1], /1,000\+ EUEE questions/);
});

test('admins can check and toggle payment requirements in Telegram', async () => {
  const paymentCalls = [];
  let paymentRequired = false;
  const { bot, replies } = createHarness({
    paymentService: {
      async getSettings() {
        paymentCalls.push(['getSettings']);
        return { paymentRequired };
      },
      async setRequired(required) {
        paymentCalls.push(['setRequired', required]);
        paymentRequired = required;
        return { paymentRequired };
      },
    },
  });

  await bot.handleUpdate(message({ text: '/payment_status' }));
  await bot.handleUpdate(message({ text: '/payment_on' }));
  await bot.handleUpdate(message({ text: '/payment_status' }));
  await bot.handleUpdate(message({ text: '/payment_off' }));

  assert.deepEqual(paymentCalls, [
    ['getSettings'],
    ['setRequired', true],
    ['getSettings'],
    ['setRequired', false],
  ]);
  assert.match(replies[0], /Payment is OFF/);
  assert.match(replies[1], /Payment is ON/);
  assert.match(replies[2], /Payment is ON/);
  assert.match(replies[3], /registered students can use the platform for free/);
});

test('lists pending users and approves only a valid user ID', async () => {
  const { bot, calls, replies } = createHarness();

  await bot.handleUpdate(message({ text: '/pending' }));
  await bot.handleUpdate(message({ text: '/approve not-a-uuid' }));
  await bot.handleUpdate(message({
    text: '/approve 123e4567-e89b-12d3-a456-426614174000',
  }));

  assert.ok(calls.some((entry) => entry[0] === 'listPendingUsers'));
  assert.ok(calls.some((entry) =>
    entry[0] === 'approveUser' &&
    entry[1] === '123e4567-e89b-12d3-a456-426614174000',
  ));
  assert.equal(replies.at(-1), 'Account approved. The student can now sign in.');
  assert.match(replies[1], /Usage: \/approve/);
});

test('includes Telegram API error details when a bot request fails', async () => {
  const { bot } = createHarness({
    fetchImpl: async () => ({
      ok: false,
      status: 409,
      async json() {
        return {
          ok: false,
          description: 'Conflict: another getUpdates request is active',
        };
      },
    }),
  });

  await assert.rejects(
    bot.handleUpdate(message({ text: '/start' })),
    /HTTP 409: Conflict: another getUpdates request is active/,
  );
});

test('validates upload metadata and uploads a PDF document', async () => {
  const uploads = [];
  const { bot, calls, replies } = createHarness({
    adminService: {
      async uploadMaterial(input) {
        uploads.push(input);
        return { title: input.title };
      },
    },
    fetchImpl: async (url, options) => {
      if (url.endsWith('/getFile')) {
        return {
          ok: true,
          async json() {
            return { ok: true, result: { file_path: 'documents/test.pdf' } };
          },
        };
      }
      if (url.includes('/file/bot')) {
        return { ok: true, async arrayBuffer() { return Buffer.from('%PDF-1.7'); } };
      }
      const body = JSON.parse(options.body);
      calls.push(body.text);
      return { ok: true, async json() { return { ok: true, result: [] }; } };
    },
  });

  await bot.handleUpdate(message({ text: '/upload_questions' }));
  await bot.handleUpdate(message({ text: '2017 Biology | Biology | 12 | 2017' }));
  await bot.handleUpdate(message({
    document: {
      file_id: 'telegram-file-id',
      file_size: 4,
      mime_type: 'application/pdf',
      file_name: 'biology.pdf',
    },
  }));

  assert.equal(uploads.length, 1);
  assert.equal(uploads[0].type, 'QUESTION_PAPER');
  assert.equal(uploads[0].examYear, 2017);
  assert.equal(uploads[0].telegramId, '7001');
  assert.equal(uploads[0].buffer.toString(), '%PDF-1.7');
  assert.match(calls.at(-1), /Uploaded "2017 Biology" to the study materials catalog/);
  assert.ok(calls.some((text) => /Now send a PDF/.test(text)));
});

test('normalizes textbook subject and grade before uploading to the catalog', async () => {
  const uploads = [];
  const { bot, replies } = createHarness({
    adminService: {
      async uploadMaterial(input) {
        uploads.push(input);
        return { title: input.title };
      },
    },
    fetchImpl: async (url, options) => {
      if (url.endsWith('/getFile')) {
        return {
          ok: true,
          async json() {
            return { ok: true, result: { file_path: 'documents/physics.pdf' } };
          },
        };
      }
      if (url.includes('/file/bot')) {
        return { ok: true, async arrayBuffer() { return Buffer.from('%PDF-1.7'); } };
      }
      const body = JSON.parse(options.body);
      replies.push(body.text);
      return { ok: true, async json() { return { ok: true, result: [] }; } };
    },
  });

  await bot.handleUpdate(message({ text: '/upload_textbook' }));
  await bot.handleUpdate(message({ text: 'Physics 9 | Art | 8 | -' }));
  assert.match(replies.at(-1), /Invalid textbook metadata/);
  await bot.handleUpdate(message({ text: 'Physics 9 | physics | Grade 9 | -' }));
  await bot.handleUpdate(message({
    document: {
      file_id: 'telegram-file-id',
      file_size: 4,
      mime_type: 'application/pdf',
      file_name: 'physics.pdf',
    },
  }));

  assert.equal(uploads.length, 1);
  assert.equal(uploads[0].type, 'TEXTBOOK');
  assert.equal(uploads[0].subject, 'Physics');
  assert.equal(uploads[0].grade, '9');
  assert.equal(uploads[0].examYear, null);
});

test('rejects uploads over 20 MB or with non-PDF content', async () => {
  const { bot, replies } = createHarness();

  await bot.handleUpdate(message({ text: '/upload_textbook' }));
  await bot.handleUpdate(message({ text: 'Textbook | Biology | 12 | -' }));
  await bot.handleUpdate(message({
    document: {
      file_id: 'telegram-file-id',
      file_size: 21 * 1024 * 1024,
      mime_type: 'application/pdf',
      file_name: 'large.pdf',
    },
  }));

  assert.equal(
    replies.at(-1),
    'Send a textbook PDF no larger than 20 MB.',
  );
});

test('allows textbook uploads larger than 20 MB with a local Telegram Bot API', async () => {
  const uploads = [];
  const { bot } = createHarness({
    apiBaseUrl: 'http://127.0.0.1:8081',
    adminService: {
      async uploadMaterial(input) {
        uploads.push(input);
        return { title: input.title };
      },
    },
    fetchImpl: async (url, options) => {
      if (url.endsWith('/getFile')) {
        return {
          ok: true,
          async json() {
            return { ok: true, result: { file_path: 'documents/large.pdf' } };
          },
        };
      }
      if (url.includes('/file/bot')) {
        return { ok: true, async arrayBuffer() { return Buffer.from('%PDF-1.7'); } };
      }
      return { ok: true, async json() { return { ok: true, result: [] }; } };
    },
  });

  await bot.handleUpdate(message({ text: '/upload_textbook' }));
  await bot.handleUpdate(message({ text: 'Chemistry | Chemistry | Grade 9 | -' }));
  await bot.handleUpdate(message({
    document: {
      file_id: 'large-telegram-file-id',
      file_size: 99 * 1024 * 1024,
      mime_type: 'application/pdf',
      file_name: 'chemistry.pdf',
    },
  }));

  assert.equal(uploads.length, 1);
  assert.equal(uploads[0].title, 'Chemistry');
});

test('reads local Bot API files only from the configured shared directory', async () => {
  const directory = await mkdtemp(path.join(os.tmpdir(), 'telegram-files-'));
  const documentPath = path.join(directory, 'large.pdf');
  await writeFile(documentPath, '%PDF-1.7');
  const uploads = [];
  const { bot } = createHarness({
    apiBaseUrl: 'http://127.0.0.1:8081',
    apiFilesDirectory: directory,
    adminService: {
      async uploadMaterial(input) {
        uploads.push(input);
        return { title: input.title };
      },
    },
    fetchImpl: async (url) => {
      if (url.endsWith('/getFile')) {
        return {
          ok: true,
          async json() {
            return { ok: true, result: { file_path: documentPath } };
          },
        };
      }
      if (url.includes('/file/bot')) {
        throw new Error('Local absolute file paths should be read directly.');
      }
      return { ok: true, async json() { return { ok: true, result: [] }; } };
    },
  });

  try {
    await bot.handleUpdate(message({ text: '/upload_textbook' }));
    await bot.handleUpdate(message({ text: 'Chemistry | Chemistry | Grade 9 | -' }));
    await bot.handleUpdate(message({
      document: {
        file_id: 'local-file-id',
        file_size: 21 * 1024 * 1024,
        mime_type: 'application/pdf',
        file_name: 'chemistry.pdf',
      },
    }));

    assert.equal(uploads.length, 1);
    assert.equal(uploads[0].buffer.toString(), '%PDF-1.7');
  } finally {
    await rm(directory, { recursive: true, force: true });
  }
});
