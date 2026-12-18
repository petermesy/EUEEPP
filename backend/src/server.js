const { loadConfig } = require('./config/env');
const { createApp } = require('./app');
const { createAuthService } = require('./services/auth.service');
const { createEmailService } = require('./services/email.service');
const { createAdminService } = require('./services/admin.service');
const { createPaymentService } = require('./services/payment.service');
const { createGuestAccessService } =
  require('./services/guest-access.service');
const { createCloudinaryUploader } = require('./services/cloudinary.service');
const { createTelegramAdminBot } = require('./services/telegram-admin-bot');
const { createQuestionSearchService } = require('./services/question-search.service');
const { createQuestionLibraryService } = require('./services/question-library.service');
const { createQuestionAnswerService } = require('./services/question-answer.service');
const { createAiChatService } = require('./services/ai-chat.service');
const { createStudyMaterialService } = require('./services/study-material.service');
const { createGeminiService } = require('./services/gemini.service');
const { createOpenAiCompatibleLlmService } = require('./services/openai-compatible-llm.service');

async function start() {
  const config = loadConfig();
  const { PrismaClient } = require('@prisma/client');
  const prisma = new PrismaClient();
  await prisma.$connect();

  const adminService = createAdminService({
    prisma,
    cloudinaryUploader: createCloudinaryUploader(config.cloudinary),
  });
  const paymentService = createPaymentService({
    prisma,
    secret: config.otpSecret,
    botUsername: config.telegram.botUsername,
    verifyEt: config.verifyEt,
  });
  const guestAccessService = createGuestAccessService({ prisma });
  const authService = createAuthService({
    prisma,
    emailService: createEmailService(config),
    config,
    paymentService,
    guestAccessService,
  });
  const telegramAdminBot = createTelegramAdminBot({
    config: config.telegram,
    adminService,
    paymentService,
  });
  const questionSearchService = createQuestionSearchService({ prisma });
  const geminiService = createGeminiService(config.gemini);
  const answerLlmService = config.llm.provider === 'groq'
    ? createOpenAiCompatibleLlmService(config.llm)
    : geminiService;
  const app = createApp({
    authService,
    questionSearchService,
    questionLibraryService: createQuestionLibraryService({ prisma }),
    questionAnswerService: createQuestionAnswerService({
      prisma,
      geminiService,
      llmService: answerLlmService,
      questionSearchService,
    }),
    aiChatService: createAiChatService({ prisma }),
    studyMaterialService: createStudyMaterialService({ prisma }),
    adminService,
    paymentService,
    notifyPaymentApproved: telegramAdminBot.notifyStudentPaymentApproved,
    guestAccessService,
    corsOrigins: config.corsOrigins,
    isProduction: config.nodeEnv === 'production',
  });
  const server = app.listen(config.port, () => {
    process.stdout.write(`EUEE Prep API listening on port ${config.port}\n`);
  });
  const stopTelegramAdminBot = telegramAdminBot.start();

  const shutdown = async () => {
    stopTelegramAdminBot();
    server.close(async () => {
      await prisma.$disconnect();
      process.exit(0);
    });
  };
  process.once('SIGINT', shutdown);
  process.once('SIGTERM', shutdown);
}

if (require.main === module) {
  start().catch((error) => {
    process.stderr.write(`API startup failed: ${error.message}\n`);
    process.exitCode = 1;
  });
}

module.exports = { start };
