const { readFile } = require('node:fs/promises');
const path = require('node:path');
const { PAYMENT_AMOUNT_ETB } = require('./payment.service');

const MAX_DOCUMENT_BYTES = 100 * 1024 * 1024;
const TELEGRAM_CLOUD_DOWNLOAD_LIMIT_BYTES = 20 * 1024 * 1024;
const UUID = /^[\da-f]{8}-([\da-f]{4}-){3}[\da-f]{12}$/i;
const PAYMENT_REFERENCE = /^[A-Za-z0-9_-]{43}$/;
const STUDENT_WELCOME = [
  'Welcome to the EUEE Prep Payment Bot!',
  '',
  `To unlock full access, pay ${PAYMENT_AMOUNT_ETB} ETB to one of these accounts:`,
  'CBE: 1000351603977',
  'Telebirr: 0974268517',
  '',
  'After paying, open the payment screen in the EUEE Prep app and tap "Send screenshot to @EUEEPP_bot". This private link connects your receipt to your student account. Press Start, then send a clear screenshot of your payment here.',
  '',
  'After your payment is verified, this bot will send you a confirmation. Full access includes 1,000+ EUEE questions, AI-powered explanations, and the AI Tutor.',
  '',
  'If you do not have a payment link yet, sign in to EUEE Prep and open the upgrade/payment screen.',
].join('\n');
const METADATA_LIMITS = { title: 200, subject: 100, grade: 40 };
const TEXTBOOK_SUBJECTS = new Map([
  ['biology', 'Biology'],
  ['chemistry', 'Chemistry'],
  ['english', 'English'],
  ['mathematics', 'Mathematics'],
  ['physics', 'Physics'],
]);
const HELP_TEXT = [
  'EUEE Prep admin bot',
  '/pending - list verified accounts awaiting approval',
  '/approve <user-id> - approve an account',
  '/payment_status - show whether payment is required',
  '/payment_on - require payment for new accounts',
  '/payment_off - disable payment and activate waiting students',
  '/pending_payments - list payment receipts awaiting review',
  'New payment screenshots are sent to admin chats automatically.',
  '/view_payment <receipt-id> - retrieve a submitted payment screenshot',
  '/verify_payment <receipt-id> <cbe|telebirr> <transaction-reference> - verify with Verify.et',
  '/payment_check <receipt-id> - check Verify.et/payment status',
  '/approve_payment <receipt-id> - manually approve a screenshot and activate the student (Verify.et not required)',
  '/reject_payment <receipt-id> - reject a payment receipt',
  '/upload_textbook - add a textbook PDF',
  '/upload_questions - add an exam-question PDF',
  '/cancel - cancel a document upload',
  '',
  'Textbooks: Title | Subject | Grade 9-12 | -',
  'Question papers: Title | Subject | Grade | Year',
].join('\n');

function createTelegramAdminBot({
  config,
  adminService,
  paymentService,
  fetchImpl = fetch,
  logger = console,
}) {
  const { token, adminIds } = config;
  const apiBaseUrl = (config.apiBaseUrl || 'https://api.telegram.org')
    .replace(/\/+$/, '');
  const apiFilesDirectory = config.apiFilesDirectory
    ? path.resolve(config.apiFilesDirectory)
    : null;
  const telegramDownloadLimit = new URL(apiBaseUrl).hostname === 'api.telegram.org'
    ? TELEGRAM_CLOUD_DOWNLOAD_LIMIT_BYTES
    : MAX_DOCUMENT_BYTES;
  const pendingUploads = new Map();
  const pendingPayments = new Map();
  let running = false;
  let offset = 0;
  let pollController;

  function isAuthorized(message) {
    return message.chat?.type === 'private' &&
      adminIds.has(String(message.from?.id));
  }

  async function telegram(method, body, signal = AbortSignal.timeout(35000)) {
    let response;
    try {
      response = await fetchImpl(
        `${apiBaseUrl}/bot${token}/${method}`,
        {
          method: 'POST',
          headers: { 'content-type': 'application/json' },
          body: JSON.stringify(body),
          signal,
        },
      );
    } catch {
      throw new Error(`Telegram ${method} request failed.`);
    }
    let result;
    try {
      result = await response.json();
    } catch {
      throw new Error(
        `Telegram ${method} returned an invalid response (HTTP ${response.status}).`,
      );
    }
    if (!response.ok || !result.ok) {
      const description = typeof result.description === 'string'
        ? `: ${result.description.slice(0, 200)}`
        : '';
      throw new Error(
        `Telegram ${method} request failed with HTTP ${response.status}${description}`,
      );
    }
    return result.result;
  }

  async function reply(chatId, text) {
    await telegram('sendMessage', { chat_id: chatId, text });
  }

  async function notifyStudentPaymentApproved(telegramUserId, { verified }) {
    if (!telegramUserId) return false;
    const text = verified
      ? 'Payment verified successfully! Your full access is now active in EUEE Prep, including 1,000+ EUEE questions, AI-powered explanations, and the AI Tutor.'
      : 'Your payment screenshot was reviewed and approved. Your full access is now active in EUEE Prep, including 1,000+ EUEE questions, AI-powered explanations, and the AI Tutor.';
    try {
      await reply(telegramUserId, text);
      return true;
    } catch (error) {
      logger.error(
        `Telegram payment confirmation could not be sent to student ${telegramUserId}: ${
          error instanceof Error ? error.message : String(error)
        }`,
      );
      return false;
    }
  }

  async function notifyAdminsOfPaymentReceipt(receiptId, file) {
    const isPhoto = file.fileType === 'photo';
    const caption = [
      'New payment screenshot received.',
      `Receipt ID: ${receiptId}`,
      'Read the transaction reference from the screenshot and check it with Verify.et:',
      `/verify_payment ${receiptId} <cbe|telebirr> <transaction-reference>`,
      'To activate immediately based on your screenshot review (final; Verify.et is optional):',
      `/approve_payment ${receiptId}`,
      `/reject_payment ${receiptId}`,
    ].join('\n');
    for (const adminId of adminIds) {
      try {
        await telegram(isPhoto ? 'sendPhoto' : 'sendDocument', {
          chat_id: adminId,
          [isPhoto ? 'photo' : 'document']: file.fileId,
          caption,
        });
      } catch (error) {
        logger.error(
          `Telegram payment notification failed for receipt ${receiptId}: ${
            error instanceof Error ? error.message : String(error)
          }`,
        );
      }
    }
  }

  function parseMetadata(text, type) {
    const parts = text.split('|').map((part) => part.trim());
    if (parts.length !== 4) return null;
    const [title, subject, grade, yearText] = parts;
    if (
      !title ||
      title.length > METADATA_LIMITS.title ||
      !subject ||
      subject.length > METADATA_LIMITS.subject ||
      !grade ||
      grade.length > METADATA_LIMITS.grade
    ) {
      return null;
    }
    if (type === 'TEXTBOOK') {
      const normalizedSubject = TEXTBOOK_SUBJECTS.get(subject.toLowerCase());
      const gradeMatch = grade.match(/^(?:grade\s*)?(9|10|11|12)$/i);
      if (!normalizedSubject || !gradeMatch || yearText !== '-') return null;
      return {
        title,
        subject: normalizedSubject,
        grade: gradeMatch[1],
        examYear: null,
      };
    }
    let examYear;
    if (yearText && yearText !== '-') {
      if (!/^\d{4}$/.test(yearText)) return null;
      examYear = Number(yearText);
      if (examYear < 1900 || examYear > new Date().getFullYear() + 1) return null;
    }
    return { title, subject, grade, examYear: examYear ?? null };
  }

  async function downloadDocument(document, type) {
    const extension = document.file_name?.toLowerCase().split('.').pop();
    const allowedMimeTypes = type === 'QUESTION_PAPER'
      ? new Set(['application/pdf', 'text/plain'])
      : new Set(['application/pdf']);
    const allowedExtensions = type === 'QUESTION_PAPER'
      ? new Set(['pdf', 'txt'])
      : new Set(['pdf']);
    if (
      !document.file_id ||
      !Number.isSafeInteger(document.file_size) ||
      document.file_size <= 0 ||
      document.file_size > telegramDownloadLimit ||
      !allowedMimeTypes.has(document.mime_type) ||
      !allowedExtensions.has(extension)
    ) {
      throw new Error(
        type === 'QUESTION_PAPER'
          ? `Send a question document as PDF or plain text, no larger than ${Math.floor(telegramDownloadLimit / 1024 / 1024)} MB.`
          : `Send a textbook PDF no larger than ${Math.floor(telegramDownloadLimit / 1024 / 1024)} MB.`,
      );
    }
    const file = await telegram('getFile', { file_id: document.file_id });
    if (!file.file_path) throw new Error('Telegram did not provide the PDF file.');
    let buffer;
    if (
      telegramDownloadLimit > TELEGRAM_CLOUD_DOWNLOAD_LIMIT_BYTES &&
      path.isAbsolute(file.file_path)
    ) {
      if (!apiFilesDirectory) {
        throw new Error(
          'Set TELEGRAM_API_FILES_DIR and mount the Telegram Bot API file directory so the backend can read this file.',
        );
      }
      const localFilePath = path.resolve(file.file_path);
      const relativePath = path.relative(apiFilesDirectory, localFilePath);
      if (
        relativePath === '' ||
        relativePath.startsWith(`..${path.sep}`) ||
        path.isAbsolute(relativePath)
      ) {
        throw new Error(
          'Telegram returned a file outside the configured TELEGRAM_API_FILES_DIR.',
        );
      }
      try {
        buffer = await readFile(localFilePath);
      } catch (error) {
        if (error.code === 'ENOENT' || error.code === 'EACCES') {
          throw new Error(
            'The backend cannot read Telegram’s local file. Mount the same file directory and check its permissions.',
            { cause: error },
          );
        }
        throw error;
      }
    } else {
      let response;
      try {
        response = await fetchImpl(
          `${apiBaseUrl}/file/bot${token}/${file.file_path}`,
          { signal: AbortSignal.timeout(300000) },
        );
      } catch {
        throw new Error('The PDF could not be downloaded from Telegram.');
      }
      if (!response.ok) {
        throw new Error('The PDF could not be downloaded from Telegram.');
      }
      buffer = Buffer.from(await response.arrayBuffer());
    }
    if (buffer.length === 0 || buffer.length > telegramDownloadLimit) {
      throw new Error(
        `The document is empty or larger than ${Math.floor(telegramDownloadLimit / 1024 / 1024)} MB.`,
      );
    }
    if (
      document.mime_type === 'application/pdf' &&
      !buffer.subarray(0, 5).equals(Buffer.from('%PDF-'))
    ) {
      throw new Error('The uploaded file is not a valid PDF.');
    }
    if (document.mime_type === 'text/plain') {
      try {
        new TextDecoder('utf-8', { fatal: true }).decode(buffer);
      } catch {
        throw new Error('Question text files must use UTF-8 encoding.');
      }
    }
    return buffer;
  }

  async function handleUploadDocument(message, state) {
    const document = message.document;
    const buffer = await downloadDocument(document, state.type);
    let material;
    try {
      material = await adminService.uploadMaterial({
        ...state,
        buffer,
        originalFileName: document.file_name,
        mimeType: document.mime_type,
        telegramId: String(message.from.id),
      });
    } catch {
      throw new Error('The document could not be saved to the study library. Please try again.');
    }
    pendingUploads.delete(String(message.from.id));
    await reply(
      message.chat.id,
      `Uploaded "${material.title}" to the study materials catalog.`,
    );
  }

  async function handleStudentPaymentMessage(message, commandName, argument) {
    const chatId = message.chat.id;
    const senderId = String(message.from.id);
    const pendingReference = pendingPayments.get(senderId);

    if (commandName === 'start' && !argument) {
      await reply(
        chatId,
        pendingReference
          ? `Welcome back to the EUEE Prep Payment Bot. Your payment request is linked. Send a clear screenshot of your ${PAYMENT_AMOUNT_ETB} ETB CBE or Telebirr payment here. We will message you after verification.`
          : STUDENT_WELCOME,
      );
      return;
    }

    if (commandName === 'help') {
      await reply(chatId, STUDENT_WELCOME);
      return;
    }

    if (commandName === 'start' && argument) {
      if (!PAYMENT_REFERENCE.test(argument) || !paymentService) {
        await reply(chatId, 'That payment link is invalid. Sign in to the app to get a new payment link.');
        return;
      }
      const valid = await paymentService.beginSubmission(argument);
      if (!valid) {
        await reply(chatId, 'This payment link has expired or its receipt was already submitted. Sign in again to check your payment status.');
        return;
      }
      pendingPayments.set(senderId, argument);
      await reply(
        chatId,
        `Welcome to the EUEE Prep Payment Bot! Your payment request is linked to your EUEE Prep account.\n\nPay ${PAYMENT_AMOUNT_ETB} ETB to CBE 1000351603977 or Telebirr 0974268517, then send a clear screenshot of your payment as a photo or image document here. We will send you a confirmation message after your payment is verified. Full access includes 1,000+ EUEE questions, AI-powered explanations, and the AI Tutor.`,
      );
      return;
    }

    if (commandName === 'cancel') {
      pendingPayments.delete(senderId);
      await reply(chatId, 'Payment receipt submission cancelled.');
      return;
    }

    if (!pendingReference) {
      await reply(chatId, 'To submit a payment screenshot, sign in to EUEE Prep and tap the payment link. This links your receipt to your account.');
      return;
    }

    let file;
    if (Array.isArray(message.photo) && message.photo.length > 0) {
      file = {
        fileId: message.photo.at(-1).file_id,
        fileUniqueId: message.photo.at(-1).file_unique_id,
        fileType: 'photo',
        fileSize: message.photo.at(-1).file_size,
      };
    } else if (message.document) {
      const document = message.document;
      const mimeType = document.mime_type?.toLowerCase();
      const extension = path.extname(document.file_name || '').toLowerCase();
      if (
        !['image/jpeg', 'image/png', 'image/webp'].includes(mimeType) ||
        !['.jpg', '.jpeg', '.png', '.webp'].includes(extension)
      ) {
        await reply(chatId, 'Send the payment screenshot as a JPG, PNG, or WebP image.');
        return;
      }
      file = {
        fileId: document.file_id,
        fileUniqueId: document.file_unique_id,
        fileType: 'document',
        fileSize: document.file_size,
        originalFileName: path.basename(document.file_name),
      };
    }
    if (!file?.fileId || (file.fileSize && file.fileSize > MAX_DOCUMENT_BYTES)) {
      await reply(chatId, 'Please send a clear payment screenshot image no larger than 100 MB.');
      return;
    }
    const submitted = await paymentService.submitReceipt({
      reference: pendingReference,
      telegramUserId: senderId,
      telegramFileId: file.fileId,
      telegramFileUniqueId: file.fileUniqueId,
      telegramFileType: file.fileType,
      originalFileName: file.originalFileName,
    });
    if (!submitted) {
      pendingPayments.delete(senderId);
      await reply(chatId, 'This payment link is no longer active. Sign in again to check your payment status.');
      return;
    }
    pendingPayments.delete(senderId);
    await notifyAdminsOfPaymentReceipt(submitted.id, file);
    await reply(chatId, 'Payment screenshot received and saved. Our admin team will check its transaction reference with Verify.et. Your free account remains available while the check is in progress.');
  }

  async function handlePaymentAdminCommand(commandName, argument, chatId, senderId) {
    if (commandName === 'verify_payment') {
      const [receiptId, bank, reference, ...extra] = argument.split(/\s+/);
      if (
        !UUID.test(receiptId || '') ||
        !['cbe', 'telebirr'].includes((bank || '').toLowerCase()) ||
        !reference ||
        extra.length > 0
      ) {
        await reply(
          chatId,
          'Usage: /verify_payment <receipt-id> <cbe|telebirr> <transaction-reference>',
        );
        return true;
      }
      let result;
      try {
        result = await paymentService.submitAdminVerification({
          receiptId,
          bank: bank.toLowerCase(),
          reference,
        });
      } catch (error) {
        if (typeof error?.status !== 'number') throw error;
        await reply(chatId, `Verify.et check failed: ${error.message}`);
        return true;
      }
      if (result.status === 'APPROVED' && result.telegramUserId) {
        await notifyStudentPaymentApproved(result.telegramUserId, {
          verified: true,
        });
      }
      await reply(
        chatId,
        result.status === 'APPROVED'
          ? 'Verify.et confirmed the payment. Full access has been unlocked for the student.'
          : result.status === 'PENDING_REVIEW'
            ? 'Verify.et did not confirm the transaction. The screenshot is still available for review; check the transaction reference and retry.'
            : 'The payment was submitted to Verify.et. The signed webhook will update the student access when verification completes. Use /payment_check <receipt-id> to check its status.',
      );
      return true;
    }
    if (commandName === 'payment_check') {
      if (!UUID.test(argument)) {
        await reply(chatId, 'Usage: /payment_check <receipt-id>');
        return true;
      }
      const receipt = await paymentService.getReceiptStatus(argument);
      const status = receipt?.status;
      const messages = {
        AWAITING_RECEIPT: 'Verify.et did not confirm this payment. The student can submit a new screenshot.',
        PENDING_REVIEW: 'This screenshot is still awaiting review. No Verify.et check is in progress.',
        VERIFYING: 'Verify.et is still processing this payment.',
        APPROVED: 'Verify.et confirmed the payment. Full access is active.',
        REJECTED: 'This payment receipt was rejected.',
        CANCELLED: 'This payment request was cancelled.',
      };
      await reply(
        chatId,
        receipt?.manuallyApproved
          ? 'You manually approved this screenshot. Full access is active; Verify.et is not required.'
          : messages[status] || 'No payment receipt was found with that ID.',
      );
      return true;
    }
    if (commandName === 'pending_payments') {
      const receipts = await paymentService.listPendingReceipts();
      if (receipts.length === 0) {
        await reply(chatId, 'There are no payment receipts awaiting review.');
        return true;
      }
      const lines = receipts.map((receipt) =>
        `${receipt.user.name} · ${receipt.user.phone}\nReceipt ID: ${receipt.id}`,
      );
      await reply(chatId, `Payment receipts awaiting review (up to 10):\n\n${lines.join('\n\n')}`);
      return true;
    }
    if (['view_payment', 'approve_payment', 'reject_payment'].includes(commandName)) {
      if (!UUID.test(argument)) {
        await reply(chatId, `Usage: /${commandName} <receipt-id>`);
        return true;
      }
      if (commandName === 'view_payment') {
        const receipt = await paymentService.getPendingReceipt(argument);
        if (!receipt) {
          await reply(chatId, 'No payment receipt is waiting with that ID.');
          return true;
        }
        const caption = `Payment receipt · ${receipt.user.name} · ${receipt.user.phone}\nReceipt ID: ${receipt.id}`;
        await telegram(
          receipt.telegramFileType === 'photo' ? 'sendPhoto' : 'sendDocument',
          {
            chat_id: chatId,
            [receipt.telegramFileType === 'photo' ? 'photo' : 'document']:
              receipt.telegramFileId,
            caption,
          },
        );
        return true;
      }
      const reviewed = await paymentService.reviewReceipt(argument, {
        approved: commandName === 'approve_payment',
        reviewedByTelegramId: senderId,
      });
      if (!reviewed) {
        await reply(chatId, 'That payment receipt is no longer awaiting review.');
        return true;
      }
      const approved = commandName === 'approve_payment';
      await reply(
        chatId,
        approved
          ? 'Payment approved. Full access has been unlocked for the student.'
          : 'Payment receipt rejected. The student can sign in to submit a new receipt.',
      );
      if (reviewed.telegramUserId) {
        if (approved) {
          await notifyStudentPaymentApproved(reviewed.telegramUserId, {
            verified: false,
          });
        } else {
          await reply(
            reviewed.telegramUserId,
            'Your payment receipt was not approved. Please sign in to EUEE Prep for instructions and submit a new screenshot.',
          );
        }
      }
      return true;
    }
    return false;
  }

  async function handlePaymentSettingCommand(commandName, chatId) {
    if (!paymentService) {
      await reply(chatId, 'Payment management is not configured.');
      return;
    }

    if (commandName === 'payment_status') {
      const { paymentRequired } = await paymentService.getSettings();
      await reply(
        chatId,
        paymentRequired
          ? 'Payment is ON. New accounts can register and use free features; an approved 200 ETB payment unlocks the full library and extended AI. Existing access entitlements are preserved.'
          : 'Payment is OFF. Registered students can use all platform features for free.',
      );
      return;
    }

    const paymentRequired = commandName === 'payment_on';
    await paymentService.setRequired(paymentRequired);
    await reply(
      chatId,
      paymentRequired
        ? 'Payment is ON. Accounts remain free to create; approved 200 ETB payments unlock protected features.'
        : 'Payment is OFF. All registered students can use the platform for free; submitted receipts were cancelled.',
    );
  }

  async function handleMessage(message) {
    if (message.chat?.type !== 'private') return;
    const chatId = message.chat.id;
    const senderId = String(message.from.id);
    const text = message.text?.trim() || '';
    const command = text.match(/^\/([a-z_]+)(?:@\w+)?(?:\s+([\s\S]*))?$/i);
    const commandName = command?.[1]?.toLowerCase();
    const argument = command?.[2]?.trim() || '';

    if (!isAuthorized(message)) {
      if (commandName && !['start', 'help', 'cancel'].includes(commandName)) return;
      try {
        await handleStudentPaymentMessage(message, commandName, argument);
      } catch (error) {
        logger.error(
          `Telegram payment receipt could not be processed: ${
            error instanceof Error ? error.message : String(error)
          }`,
        );
        await reply(chatId, 'The payment receipt could not be submitted. Please try again or return to the app for a new payment link.');
      }
      return;
    }

    if (commandName === 'start' || commandName === 'help') {
      await reply(chatId, HELP_TEXT);
      return;
    }
    if (['payment_status', 'payment_on', 'payment_off'].includes(commandName)) {
      await handlePaymentSettingCommand(commandName, chatId);
      return;
    }
    if (
      [
        'pending_payments',
        'view_payment',
        'verify_payment',
        'payment_check',
        'approve_payment',
        'reject_payment',
      ]
        .includes(commandName)
    ) {
      if (!paymentService) {
        await reply(chatId, 'Payment approval is not configured.');
        return;
      }
      await handlePaymentAdminCommand(commandName, argument, chatId, senderId);
      return;
    }
    if (commandName === 'cancel') {
      pendingUploads.delete(senderId);
      await reply(chatId, 'Upload cancelled.');
      return;
    }
    if (commandName === 'pending') {
      const users = await adminService.listPendingUsers();
      if (users.length === 0) {
        await reply(chatId, 'There are no verified accounts awaiting approval.');
        return;
      }
      const lines = users.map((user) =>
        `${user.name} <${user.email}>\nID: ${user.id}`,
      );
      await reply(chatId, `Pending accounts (up to 10):\n\n${lines.join('\n\n')}`);
      return;
    }
    if (commandName === 'approve') {
      if (!UUID.test(argument)) {
        await reply(chatId, 'Usage: /approve <user-id>');
        return;
      }
      const approved = await adminService.approveUser(argument);
      await reply(
        chatId,
        approved
          ? 'Account approved. The student can now sign in.'
          : 'No verified account is awaiting approval with that ID.',
      );
      return;
    }
    if (commandName === 'upload_textbook' || commandName === 'upload_questions') {
      pendingUploads.set(senderId, {
        type: commandName === 'upload_textbook' ? 'TEXTBOOK' : 'QUESTION_PAPER',
        step: 'metadata',
      });
      await reply(
        chatId,
        commandName === 'upload_textbook'
          ? 'Send: Title | Subject | Grade (9-12) | -\nSubject must be Physics, Chemistry, Biology, English, or Mathematics.'
          : 'Send: Title | Subject | Grade | Year\nUse - for Year if it does not apply.',
      );
      return;
    }

    const state = pendingUploads.get(senderId);
    if (!state) {
      await reply(chatId, 'Use /help to see available admin commands.');
      return;
    }
    if (state.step === 'metadata') {
      const metadata = parseMetadata(text, state.type);
      if (!metadata) {
        await reply(
          chatId,
          state.type === 'TEXTBOOK'
            ? 'Invalid textbook metadata. Use: Title | Physics/Chemistry/Biology/English/Mathematics | Grade 9-12 | -'
            : 'Invalid metadata. Use: Title | Subject | Grade | Year',
        );
        return;
      }
      pendingUploads.set(senderId, { ...state, ...metadata, step: 'document' });
      await reply(
        chatId,
        state.type === 'QUESTION_PAPER'
          ? `Now send a PDF or UTF-8 plain-text document (maximum ${Math.floor(telegramDownloadLimit / 1024 / 1024)} MB).`
          : `Now send the textbook PDF as a document (maximum ${Math.floor(telegramDownloadLimit / 1024 / 1024)} MB).`,
      );
      return;
    }
    if (!message.document) {
      await reply(chatId, 'Please attach the PDF as a document, or use /cancel.');
      return;
    }
    try {
      await handleUploadDocument(message, state);
    } catch (error) {
      await reply(chatId, error.message || 'Upload failed. Please try again.');
    }
  }

  async function handleUpdate(update) {
    if (update.message) await handleMessage(update.message);
  }

  async function poll() {
    while (running) {
      pollController = new AbortController();
      try {
        const updates = await telegram('getUpdates', {
          offset,
          timeout: 25,
          allowed_updates: ['message'],
        }, pollController.signal);
        for (const update of updates) {
          offset = update.update_id + 1;
          try {
            await handleUpdate(update);
          } catch (error) {
            const details = error instanceof Error ? error.message : String(error);
            logger.error(`Telegram admin bot could not process an update: ${details}`);
            if (update.message?.chat?.id && isAuthorized(update.message)) {
              await reply(update.message.chat.id, 'That admin action failed. Please try again.');
            }
          }
        }
      } catch (error) {
        if (running) {
          const details = error instanceof Error ? error.message : String(error);
          logger.error(`Telegram admin bot polling failed: ${details}`);
          await new Promise((resolve) => setTimeout(resolve, 3000));
        }
      } finally {
        pollController = undefined;
      }
    }
  }

  function start() {
    if (!token || adminIds.size === 0) return () => {};
    if (running) return () => stop();
    running = true;
    void poll();
    return () => stop();
  }

  function stop() {
    running = false;
    pollController?.abort();
  }

  return {
    start,
    stop,
    handleUpdate,
    notifyStudentPaymentApproved,
  };
}

module.exports = {
  createTelegramAdminBot,
  MAX_DOCUMENT_BYTES,
  TELEGRAM_CLOUD_DOWNLOAD_LIMIT_BYTES,
};
