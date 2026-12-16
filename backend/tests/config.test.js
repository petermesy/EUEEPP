const test = require('node:test');
const assert = require('node:assert/strict');
const { loadConfig } = require('../src/config/env');

const baseEnv = {
  JWT_ACCESS_SECRET: 'test-access-secret',
  OTP_HMAC_SECRET: 'test-otp-secret',
};

test('parses only numeric Telegram admin IDs', () => {
  const config = loadConfig({
    ...baseEnv,
    TELEGRAM_BOT_TOKEN: 'test-token',
    TELEGRAM_ADMIN_IDS: '12345, 67890',
  });

  assert.deepEqual([...config.telegram.adminIds], ['12345', '67890']);
});

test('allows configuring a local Telegram Bot API endpoint', () => {
  const config = loadConfig({
    ...baseEnv,
    TELEGRAM_BOT_TOKEN: 'test-token',
    TELEGRAM_ADMIN_IDS: '12345',
    TELEGRAM_API_BASE_URL: 'http://telegram-bot-api:8081',
    TELEGRAM_API_FILES_DIR: '/var/lib/telegram-bot-api',
  });

  assert.equal(config.telegram.apiBaseUrl, 'http://telegram-bot-api:8081');
  assert.equal(config.telegram.apiFilesDirectory, '/var/lib/telegram-bot-api');
});

test('requires Telegram admin IDs when a bot token is configured', () => {
  assert.throws(
    () => loadConfig({ ...baseEnv, TELEGRAM_BOT_TOKEN: 'test-token' }),
    /TELEGRAM_ADMIN_IDS must be configured/,
  );
});

test('rejects non-numeric Telegram admin IDs', () => {
  assert.throws(
    () => loadConfig({
      ...baseEnv,
      TELEGRAM_BOT_TOKEN: 'test-token',
      TELEGRAM_ADMIN_IDS: 'not-an-id',
    }),
    /numeric Telegram user IDs/,
  );
});

test('loads optional Gemini configuration without requiring a secret', () => {
  const config = loadConfig({
    ...baseEnv,
    GEMINI_API_KEY: 'test-gemini-key',
    GEMINI_EMBEDDING_MODEL: 'test-embedding-model',
    GEMINI_GENERATION_MODEL: 'test-generation-model',
  });
  assert.deepEqual(config.gemini, {
    apiKey: 'test-gemini-key',
    embeddingModel: 'test-embedding-model',
    generationModel: 'test-generation-model',
  });
  assert.equal(loadConfig(baseEnv).gemini.apiKey, undefined);
});

test('loads optional Verify.et secrets without exposing or requiring them', () => {
  const config = loadConfig({
    ...baseEnv,
    VERIFY_ET_API_KEY: 'server-key',
    VERIFY_ET_WEBHOOK_SECRET: 'webhook-secret',
  });

  assert.deepEqual(config.verifyEt, {
    apiKey: 'server-key',
    webhookSecret: 'webhook-secret',
  });
  assert.deepEqual(loadConfig(baseEnv).verifyEt, {
    apiKey: '',
    webhookSecret: '',
  });
});

test('loads an OpenAI-compatible answer-generation provider', () => {
  const config = loadConfig({
    ...baseEnv,
    LLM_PROVIDER: 'groq',
    LLM_API_KEY: 'test-groq-key',
    LLM_BASE_URL: 'https://api.groq.com/openai/v1',
    LLM_MODEL: 'openai/gpt-oss-120b',
  });

  assert.deepEqual(config.llm, {
    provider: 'groq',
    apiKey: 'test-groq-key',
    baseUrl: 'https://api.groq.com/openai/v1',
    model: 'openai/gpt-oss-120b',
  });
});
