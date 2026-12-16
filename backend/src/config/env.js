require('dotenv').config();
const path = require('node:path');

dotenvConfigRagProvider();

function dotenvConfigRagProvider() {
  require('dotenv').config({
    path: path.resolve(__dirname, '../../../RAG/postgres_pgvector/.env'),
    override: false,
  });
}

function required(name, value) {
  if (!value) {
    throw new Error(`${name} must be configured`);
  }
  return value;
}

function loadConfig(env = process.env) {
  const isProduction = env.NODE_ENV === 'production';
  const accessSecret = required('JWT_ACCESS_SECRET', env.JWT_ACCESS_SECRET);
  const otpSecret = required('OTP_HMAC_SECRET', env.OTP_HMAC_SECRET);
  if (isProduction && (accessSecret.length < 32 || otpSecret.length < 32)) {
    throw new Error('Production JWT and OTP secrets must be at least 32 characters');
  }
  const telegramBotToken = env.TELEGRAM_BOT_TOKEN || '';
  const telegramAdminIds = (env.TELEGRAM_ADMIN_IDS || '')
    .split(',')
    .map((id) => id.trim())
    .filter(Boolean);
  if (telegramBotToken && telegramAdminIds.length === 0) {
    throw new Error('TELEGRAM_ADMIN_IDS must be configured when the Telegram bot is enabled');
  }
  if (telegramAdminIds.some((id) => !/^\d+$/.test(id))) {
    throw new Error('TELEGRAM_ADMIN_IDS must contain numeric Telegram user IDs');
  }

  return {
    nodeEnv: env.NODE_ENV || 'development',
    port: Number(env.PORT || 3000),
    accessSecret,
    accessTtl: env.JWT_ACCESS_TTL || '15m',
    refreshTokenDays: Number(env.REFRESH_TOKEN_DAYS || 30),
    otpSecret,
    otpTtlMinutes: Number(env.OTP_TTL_MINUTES || 10),
    otpMaxAttempts: Number(env.OTP_MAX_ATTEMPTS || 5),
    otpResendCooldownSeconds: Number(env.OTP_RESEND_COOLDOWN_SECONDS || 60),
    otpMaxResendsPerHour: Number(env.OTP_MAX_RESENDS_PER_HOUR || 5),
    smtp: {
      host: env.SMTP_HOST,
      port: Number(env.SMTP_PORT || 587),
      secure: env.SMTP_SECURE === 'true',
      user: env.SMTP_USER,
      password: env.SMTP_PASSWORD,
      from: env.SMTP_FROM,
    },
    corsOrigins: (env.CORS_ORIGINS || '')
      .split(',')
      .map((origin) => origin.trim())
      .filter(Boolean),
    telegram: {
      token: telegramBotToken,
      adminIds: new Set(telegramAdminIds),
      botUsername: (env.TELEGRAM_BOT_USERNAME || 'EUEEPP_bot').replace(/^@/, ''),
      apiBaseUrl: env.TELEGRAM_API_BASE_URL || 'https://api.telegram.org',
      apiFilesDirectory: env.TELEGRAM_API_FILES_DIR,
    },
    verifyEt: {
      apiKey: env.VERIFY_ET_API_KEY || '',
      webhookSecret: env.VERIFY_ET_WEBHOOK_SECRET || '',
    },
    cloudinary: {
      cloudName: env.CLOUDINARY_CLOUD_NAME,
      apiKey: env.CLOUDINARY_API_KEY,
      apiSecret: env.CLOUDINARY_API_SECRET,
      folder: env.CLOUDINARY_CONTENT_FOLDER || 'euee-prep',
    },
    gemini: {
      apiKey: env.GEMINI_API_KEY,
      embeddingModel: env.GEMINI_EMBEDDING_MODEL || 'gemini-embedding-001',
      generationModel: env.GEMINI_GENERATION_MODEL || 'gemini-2.5-flash',
    },
    llm: {
      provider: (env.LLM_PROVIDER || 'gemini').toLowerCase(),
      apiKey: env.LLM_API_KEY,
      baseUrl: env.LLM_BASE_URL,
      model: env.LLM_MODEL,
    },
  };
}

module.exports = { loadConfig };
