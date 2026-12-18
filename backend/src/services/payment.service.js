const crypto = require('node:crypto');

const PAYMENT_SETTING_KEY = 'payment_required';
const PAYMENT_AMOUNT_ETB = 200;
const ACTIVE_RECEIPT_STATUSES = [
  'AWAITING_RECEIPT',
  'VERIFYING',
  'PENDING_REVIEW',
];
const RECEIPT_REFERENCE_PATTERN = /^[A-Za-z0-9_-]{43}$/;
const VERIFY_ET_SIGNATURE_TOLERANCE_MS = 5 * 60 * 1000;
const UNCONFIRMED_MESSAGE =
  'We could not confirm the expected amount and destination. Check the transaction details or send your payment screenshot to our Telegram bot for manual review.';

function createPaymentService({
  prisma,
  secret,
  botUsername = 'EUEEPP_bot',
  verifyEt = {},
  fetchImpl = globalThis.fetch,
  clock = () => new Date(),
}) {
  function hashReference(reference) {
    return crypto.createHash('sha256').update(reference).digest('hex');
  }

  function createReference(userId, receiptId) {
    return crypto
      .createHmac('sha256', secret)
      .update(`${userId}:${receiptId}:payment-receipt`)
      .digest('base64url');
  }

  async function isRequired(transaction = prisma) {
    const setting = await transaction.appSetting.findUnique({
      where: { key: PAYMENT_SETTING_KEY },
    });
    return setting?.value === 'true';
  }

  async function getSettings() {
    return { paymentRequired: await isRequired() };
  }

  async function setRequired(paymentRequired) {
    if (typeof paymentRequired !== 'boolean') {
      throw new TypeError('paymentRequired must be a boolean.');
    }

    return prisma.$transaction(async (transaction) => {
      await transaction.appSetting.upsert({
        where: { key: PAYMENT_SETTING_KEY },
        update: { value: String(paymentRequired) },
        create: { key: PAYMENT_SETTING_KEY, value: String(paymentRequired) },
      });

      if (!paymentRequired) {
        await transaction.user.updateMany({
          where: { status: 'PENDING_PAYMENT' },
          data: { status: 'ACTIVE' },
        });
        await transaction.paymentReceipt.updateMany({
          where: { status: { in: ACTIVE_RECEIPT_STATUSES } },
          data: { status: 'CANCELLED', updatedAt: clock() },
        });
      }

      return { paymentRequired };
    });
  }

  async function getPaymentRequest(userId, hasPaidAccess = false) {
    if (hasPaidAccess) {
      return {
        status: 'APPROVED',
        reference: null,
        amountEtb: PAYMENT_AMOUNT_ETB,
        botUsername,
      };
    }
    const current = await prisma.paymentReceipt.findFirst({
      where: { userId, status: { in: ACTIVE_RECEIPT_STATUSES } },
      orderBy: { createdAt: 'desc' },
    });
    if (current?.status === 'PENDING_REVIEW') {
      return {
        status: current.status,
        reference: null,
        amountEtb: PAYMENT_AMOUNT_ETB,
        botUsername,
        verificationMessage: current.verificationMessage,
      };
    }

    const receipt = current || { id: crypto.randomUUID(), status: 'AWAITING_RECEIPT' };
    const reference = createReference(userId, receipt.id);
    if (!current) {
      await prisma.paymentReceipt.create({
        data: {
          id: receipt.id,
          userId,
          referenceHash: hashReference(reference),
          status: 'AWAITING_RECEIPT',
        },
      });
    }

    return {
      status: receipt.status,
      reference: receipt.status === 'VERIFYING' ? null : reference,
      amountEtb: PAYMENT_AMOUNT_ETB,
      botUsername,
      verificationMessage: receipt.verificationMessage,
    };
  }

  function getVerificationAccount(bank) {
    return bank === 'cbe' ? '1000351603977' : '0974268517';
  }

  function makeIdempotencyKey(receiptId, bank, reference) {
    const digest = crypto
      .createHash('sha256')
      .update(`${bank}:${reference}`)
      .digest('hex')
      .slice(0, 32);
    return `eueep-${receiptId}-${digest}`;
  }

  function verifyWebhookSignature({ rawBody, timestamp, signature }) {
    if (
      !verifyEt.webhookSecret ||
      !Buffer.isBuffer(rawBody) ||
      typeof timestamp !== 'string' ||
      typeof signature !== 'string'
    ) {
      return false;
    }
    const sentAt = Date.parse(timestamp);
    if (
      !Number.isFinite(sentAt) ||
      Math.abs(clock().getTime() - sentAt) > VERIFY_ET_SIGNATURE_TOLERANCE_MS
    ) {
      return false;
    }
    const expected = crypto
      .createHmac('sha256', verifyEt.webhookSecret)
      .update(`${timestamp}.${rawBody.toString('utf8')}`)
      .digest();
    return signature.split(',').some((part) => {
      const actualHex = part.trim().replace(/^sha256=/, '');
      if (!/^[a-f\d]{64}$/i.test(actualHex)) return false;
      const actual = Buffer.from(actualHex, 'hex');
      return actual.length === expected.length &&
        crypto.timingSafeEqual(actual, expected);
    });
  }

  async function applyVerificationResult(requestId, result) {
    const receipt = await prisma.paymentReceipt.findUnique({
      where: { verifyEtRequestId: requestId },
    });
    if (!receipt || receipt.status !== 'VERIFYING') return false;

    const amount = Number(result?.amount);
    const verified = result?.status === 'success' &&
      result?.verified === true &&
      result?.currency === 'ETB' &&
      Number.isFinite(amount) &&
      Math.round(amount * 100) === PAYMENT_AMOUNT_ETB * 100 &&
      result?.settlementAccountMatch?.matched === true;

    if (!verified) {
      await prisma.paymentReceipt.updateMany({
        where: {
          id: receipt.id,
          status: 'VERIFYING',
          verifyEtRequestId: requestId,
        },
        data: {
          status: receipt.telegramFileId ? 'PENDING_REVIEW' : 'AWAITING_RECEIPT',
          verificationMessage: UNCONFIRMED_MESSAGE,
        },
      });
      return false;
    }

    try {
      return await prisma.$transaction(async (transaction) => {
        const current = await transaction.paymentReceipt.findFirst({
          where: {
            id: receipt.id,
            status: 'VERIFYING',
            verifyEtRequestId: requestId,
          },
          select: { userId: true, telegramUserId: true },
        });
        if (!current) return false;

        const updated = await transaction.paymentReceipt.updateMany({
          where: {
            id: receipt.id,
            status: 'VERIFYING',
            verifyEtRequestId: requestId,
          },
          data: {
            status: 'APPROVED',
            verificationMessage: null,
            verificationAmountEtb: String(result.amount),
            verificationCurrency: result.currency,
            reviewedAt: clock(),
          },
        });
        if (updated.count !== 1) return false;

        const user = await transaction.user.updateMany({
          where: {
            id: current.userId,
            status: { in: ['ACTIVE', 'PENDING_PAYMENT'] },
            hasPaidAccess: false,
          },
          data: { status: 'ACTIVE', hasPaidAccess: true },
        });
        if (user.count !== 1) {
          const error = new Error('Payment approval became unavailable.');
          error.code = 'PAYMENT_REVIEW_CONFLICT';
          throw error;
        }
        return {
          approved: true,
          telegramUserId: current.telegramUserId,
        };
      });
    } catch (error) {
      if (['P2002', 'PAYMENT_REVIEW_CONFLICT'].includes(error.code)) return false;
      throw error;
    }
  }

  async function submitVerification({
    userId,
    receiptId,
    bank,
    reference,
    fromAdmin = false,
  }) {
    if (!verifyEt.apiKey || !verifyEt.webhookSecret) {
      const error = new Error(
        'Automatic payment verification is not fully configured. Send your receipt screenshot to Telegram for manual review.',
      );
      error.status = 503;
      throw error;
    }
    if (!['cbe', 'telebirr'].includes(bank)) {
      const error = new Error('Choose CBE or Telebirr.');
      error.status = 400;
      throw error;
    }
    if (typeof reference !== 'string' || !/^[A-Za-z0-9._/-]{3,160}$/.test(reference)) {
      const error = new Error('Enter a valid payment transaction reference.');
      error.status = 400;
      throw error;
    }
    if (!await isRequired()) {
      const error = new Error('Paid access is not currently required.');
      error.status = 403;
      throw error;
    }

    let receipt = receiptId
      ? await prisma.paymentReceipt.findFirst({
          where: {
            id: receiptId,
            ...(userId ? { userId } : {}),
            status: { in: ACTIVE_RECEIPT_STATUSES },
          },
        })
      : await prisma.paymentReceipt.findFirst({
          where: { userId, status: { in: ACTIVE_RECEIPT_STATUSES } },
          orderBy: { createdAt: 'desc' },
        });
    if (receipt && userId && receipt.userId !== userId) receipt = null;
    if (receipt && fromAdmin && receipt.status !== 'PENDING_REVIEW' &&
        receipt.status !== 'VERIFYING') {
      receipt = null;
    }
    if (!receipt) {
      if (receiptId) {
        const error = new Error(
          'That screenshot receipt is not awaiting Verify.et verification.',
        );
        error.status = 409;
        throw error;
      }
      await getPaymentRequest(userId);
      receipt = await prisma.paymentReceipt.findFirst({
        where: { userId, status: { in: ACTIVE_RECEIPT_STATUSES } },
        orderBy: { createdAt: 'desc' },
      });
    }
    if (!receipt) throw new Error('Could not create a payment verification request.');
    if (
      receipt.status === 'VERIFYING' &&
      (receipt.verificationBank !== bank ||
        receipt.verificationTransactionHash !==
          hashReference(`${bank}:${reference}`))
    ) {
      const error = new Error(
        'A payment verification is already in progress. Wait for its result before submitting another reference.',
      );
      error.status = 409;
      throw error;
    }
    if (receipt.status !== 'VERIFYING') {
      const expectedStatus = fromAdmin ? 'PENDING_REVIEW' : 'AWAITING_RECEIPT';
      if (receipt.status !== expectedStatus) {
        const error = new Error(
          'This payment request is already being reviewed. Refresh its status.',
        );
        error.status = 409;
        throw error;
      }
      let claimed;
      try {
        claimed = await prisma.paymentReceipt.updateMany({
          where: { id: receipt.id, status: expectedStatus },
          data: {
            status: 'VERIFYING',
            verificationBank: bank,
            verificationTransactionHash: hashReference(`${bank}:${reference}`),
            verificationMessage: null,
            submittedAt: clock(),
          },
        });
      } catch (error) {
        if (error.code !== 'P2002') throw error;
        const conflict = new Error(
          'This transaction reference has already been used for a payment request.',
        );
        conflict.status = 409;
        throw conflict;
      }
      if (claimed.count !== 1) {
        const error = new Error(
          'This payment request is already being processed. Refresh its status.',
        );
        error.status = 409;
        throw error;
      }
    }

    const idempotencyKey = makeIdempotencyKey(receipt.id, bank, reference);
    const payload = {
      bank,
      settlementAccount: getVerificationAccount(bank),
      ...(bank === 'cbe'
        ? { reference }
        : { transactionNumber: reference }),
    };
    let response;
    try {
      response = await fetchImpl('https://verify.et/api/verify', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'x-api-key': verifyEt.apiKey,
          'Idempotency-Key': idempotencyKey,
        },
        body: JSON.stringify(payload),
        signal: AbortSignal.timeout(45_000),
      });
    } catch {
      const error = new Error(
        'Verify.et could not be reached. Your request is safe to retry with the same transaction reference.',
      );
      error.status = 503;
      throw error;
    }

    let body;
    try {
      body = await response.json();
    } catch {
      const error = new Error('Verify.et returned an unreadable response.');
      error.status = 502;
      throw error;
    }
    if (response.status !== 200 && response.status !== 202) {
      await prisma.paymentReceipt.updateMany({
        where: { id: receipt.id, status: 'VERIFYING' },
        data: {
          status: fromAdmin ? 'PENDING_REVIEW' : 'AWAITING_RECEIPT',
          verificationMessage:
            'The transaction could not be checked. Confirm the reference and try again, or send your screenshot to Telegram.',
        },
      });
      const error = new Error(
        response.status === 402
          ? 'Automatic verification is temporarily unavailable. Send your screenshot to Telegram for manual review.'
          : 'We could not verify that transaction. Check the reference and try again, or send your screenshot to Telegram.',
      );
      error.status = response.status === 402 ? 503 : 400;
      throw error;
    }
    if (typeof body?.requestId !== 'string' || !body.requestId) {
      const error = new Error('Verify.et did not return a verification request ID.');
      error.status = 502;
      throw error;
    }
    await prisma.paymentReceipt.updateMany({
      where: { id: receipt.id, status: 'VERIFYING' },
      data: { verifyEtRequestId: body.requestId },
    });

    if (
      response.status === 200 &&
      body.verification?.processingStatus === 'completed'
    ) {
      const result = Array.isArray(body.data) ? body.data[0] : body.data;
      const approval = await applyVerificationResult(body.requestId, result);
      if (approval?.approved) {
        return fromAdmin
          ? {
              ...(await getReceiptStatus(receipt.id)),
              telegramUserId: approval.telegramUserId,
            }
          : getPaymentRequest(userId, true);
      }
    }
    return fromAdmin
      ? getReceiptStatus(receipt.id)
      : getPaymentRequest(userId);
  }

  async function submitAdminVerification({ receiptId, bank, reference }) {
    const receipt = await prisma.paymentReceipt.findFirst({
      where: { id: receiptId, status: { in: ACTIVE_RECEIPT_STATUSES } },
      select: { userId: true },
    });
    if (!receipt) {
      const error = new Error(
        'That screenshot receipt is not awaiting Verify.et verification.',
      );
      error.status = 409;
      throw error;
    }
    return submitVerification({
      userId: receipt.userId,
      receiptId,
      bank,
      reference,
      fromAdmin: true,
    });
  }

  async function handleVerifyEtWebhook({
    rawBody,
    timestamp,
    signature,
    isTest,
  }) {
    if (!verifyWebhookSignature({ rawBody, timestamp, signature })) {
      const error = new Error('Invalid Verify.et webhook signature.');
      error.status = 401;
      throw error;
    }
    if (isTest) return false;

    let event;
    try {
      event = JSON.parse(rawBody.toString('utf8'));
    } catch {
      const error = new Error('Invalid Verify.et webhook payload.');
      error.status = 400;
      throw error;
    }
    if (
      event?.event !== 'verification.completed' ||
      typeof event.requestId !== 'string' ||
      event.data?.processingStatus !== 'completed'
    ) {
      return false;
    }
    return applyVerificationResult(event.requestId, event.data);
  }

  async function beginSubmission(reference) {
    if (typeof reference !== 'string' || !RECEIPT_REFERENCE_PATTERN.test(reference)) {
      return false;
    }
    if (!await isRequired()) return false;
    const receipt = await prisma.paymentReceipt.findUnique({
      where: { referenceHash: hashReference(reference) },
      include: { user: { select: { status: true, hasPaidAccess: true } } },
    });
    return Boolean(
      receipt &&
      receipt.status === 'AWAITING_RECEIPT' &&
      ['ACTIVE', 'PENDING_PAYMENT'].includes(receipt.user.status) &&
      receipt.user.hasPaidAccess !== true,
    );
  }

  async function submitReceipt({
    reference,
    telegramUserId,
    telegramFileId,
    telegramFileUniqueId,
    telegramFileType,
    originalFileName,
  }) {
    if (typeof reference !== 'string' || !RECEIPT_REFERENCE_PATTERN.test(reference)) {
      return false;
    }
    if (!await isRequired()) return false;
    const receipt = await prisma.paymentReceipt.findUnique({
      where: { referenceHash: hashReference(reference) },
      include: { user: { select: { status: true, hasPaidAccess: true } } },
    });
    if (
      !receipt ||
      receipt.status !== 'AWAITING_RECEIPT' ||
      !['ACTIVE', 'PENDING_PAYMENT'].includes(receipt.user.status) ||
      receipt.user.hasPaidAccess === true
    ) {
      return false;
    }
    const result = await prisma.paymentReceipt.updateMany({
      where: { id: receipt.id, status: 'AWAITING_RECEIPT' },
      data: {
        status: 'PENDING_REVIEW',
        telegramUserId,
        telegramFileId,
        telegramFileUniqueId,
        telegramFileType,
        originalFileName,
        submittedAt: clock(),
      },
    });
    return result.count === 1 ? { id: receipt.id } : false;
  }

  async function listPendingReceipts() {
    return prisma.paymentReceipt.findMany({
      where: { status: 'PENDING_REVIEW' },
      include: {
        user: { select: { id: true, name: true, phone: true, email: true } },
      },
      orderBy: { submittedAt: 'asc' },
      take: 10,
    });
  }

  async function getPendingReceipt(receiptId) {
    return prisma.paymentReceipt.findFirst({
      where: { id: receiptId, status: 'PENDING_REVIEW' },
      include: {
        user: { select: { id: true, name: true, phone: true, email: true } },
      },
    });
  }

  async function getReceiptStatus(receiptId) {
    const receipt = await prisma.paymentReceipt.findUnique({
      where: { id: receiptId },
      select: { status: true, reviewedByTelegramId: true },
    });
    return receipt
      ? {
          status: receipt.status,
          manuallyApproved: receipt.status === 'APPROVED' &&
            Boolean(receipt.reviewedByTelegramId),
        }
      : null;
  }

  async function reviewReceipt(receiptId, { approved, reviewedByTelegramId }) {
    if (typeof approved !== 'boolean') {
      throw new TypeError('approved must be a boolean.');
    }
    const nextStatus = approved ? 'APPROVED' : 'REJECTED';
    try {
      return await prisma.$transaction(async (transaction) => {
        const receipt = await transaction.paymentReceipt.findFirst({
          where: { id: receiptId, status: 'PENDING_REVIEW' },
          select: { userId: true },
        });
        if (!receipt) return null;

        if (approved) {
          const user = await transaction.user.updateMany({
            where: {
              id: receipt.userId,
              status: { in: ['ACTIVE', 'PENDING_PAYMENT'] },
              hasPaidAccess: false,
            },
            data: { status: 'ACTIVE', hasPaidAccess: true },
          });
          if (user.count !== 1) {
            throw new Error('The student is no longer waiting for payment approval.');
          }
        }

        const updated = await transaction.paymentReceipt.updateMany({
          where: { id: receiptId, status: 'PENDING_REVIEW' },
          data: {
            status: nextStatus,
            reviewedAt: clock(),
            reviewedByTelegramId,
          },
        });
        if (updated.count !== 1) {
          throw new Error('The payment receipt was reviewed by another administrator.');
        }
        return {
          userId: receipt.userId,
          telegramUserId: (
            await transaction.paymentReceipt.findUnique({
              where: { id: receiptId },
              select: { telegramUserId: true },
            })
          )?.telegramUserId,
        };
      });
    } catch (error) {
      if (
        error.message === 'The student is no longer waiting for payment approval.' ||
        error.message === 'The payment receipt was reviewed by another administrator.'
      ) {
        return null;
      }
      throw error;
    }
  }

  return {
    getSettings,
    setRequired,
    isRequired,
    botUsername,
    getPaymentRequest,
    submitVerification,
    submitAdminVerification,
    handleVerifyEtWebhook,
    beginSubmission,
    submitReceipt,
    listPendingReceipts,
    getPendingReceipt,
    getReceiptStatus,
    reviewReceipt,
  };
}

module.exports = {
  createPaymentService,
  PAYMENT_AMOUNT_ETB,
  PAYMENT_SETTING_KEY,
};
