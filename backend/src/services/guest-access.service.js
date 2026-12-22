const crypto = require('node:crypto');
const { HttpError } = require('../errors/http-error');

const GUEST_ACCESS_SETTING_KEY = 'guest_access';
const FREE_ACCOUNT_SAMPLE_EXERCISES_PER_DAY = 3;
const DEFAULT_GUEST_ACCESS_SETTINGS = Object.freeze({
  enabled: true,
  aiQuestionsPerDay: 3,
  sampleExercisesPerDay: 1,
  practiceQuestionLimit: 10,
  textbookPreviewCount: 1,
  textbookPreviewPages: 5,
});
const SETTING_LIMITS = Object.freeze({
  aiQuestionsPerDay: [0, 50],
  sampleExercisesPerDay: [0, 10],
  practiceQuestionLimit: [1, 10],
  textbookPreviewCount: [0, 20],
  textbookPreviewPages: [1, 30],
});
const INSTALLATION_ID_PATTERN =
  /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

function createGuestAccessService({ prisma, clock = () => new Date() }) {
  function installationHash(installationId) {
    if (
      typeof installationId !== 'string' ||
      !INSTALLATION_ID_PATTERN.test(installationId)
    ) {
      throw new HttpError(400, 'A valid guest installation ID is required.');
    }
    return crypto.createHash('sha256').update(installationId).digest('hex');
  }

  function usageDate(now) {
    return new Date(Date.UTC(
      now.getUTCFullYear(),
      now.getUTCMonth(),
      now.getUTCDate(),
    ));
  }

  function nextResetAt(date) {
    return new Date(date.getTime() + 24 * 60 * 60 * 1000).toISOString();
  }

  function validateSettings(settings) {
    if (!settings || typeof settings !== 'object' ||
        typeof settings.enabled !== 'boolean') {
      throw new HttpError(400, 'Guest access settings are invalid.');
    }
    const result = { enabled: settings.enabled };
    for (const [key, [minimum, maximum]] of Object.entries(SETTING_LIMITS)) {
      if (!Number.isInteger(settings[key]) ||
          settings[key] < minimum ||
          settings[key] > maximum) {
        throw new HttpError(
          400,
          `${key} must be a whole number between ${minimum} and ${maximum}.`,
        );
      }
      result[key] = settings[key];
    }
    return result;
  }

  async function getSettings() {
    const setting = await prisma.appSetting.findUnique({
      where: { key: GUEST_ACCESS_SETTING_KEY },
    });
    if (!setting) return { ...DEFAULT_GUEST_ACCESS_SETTINGS };
    let saved;
    try {
      saved = JSON.parse(setting.value);
    } catch (error) {
      throw new Error('Stored guest access settings are not valid JSON.', {
        cause: error,
      });
    }
    return validateSettings({
      ...DEFAULT_GUEST_ACCESS_SETTINGS,
      ...saved,
    });
  }

  async function setSettings(settings) {
    const validated = validateSettings(settings);
    await prisma.appSetting.upsert({
      where: { key: GUEST_ACCESS_SETTING_KEY },
      update: { value: JSON.stringify(validated) },
      create: {
        key: GUEST_ACCESS_SETTING_KEY,
        value: JSON.stringify(validated),
      },
    });
    return validated;
  }

  async function consumeWithHash(hash, feature, { isAccount = false } = {}) {
    const settings = await getSettings();
    if (!isAccount && !settings.enabled) {
      throw new HttpError(403, 'Guest access is currently unavailable.');
    }

    const isAiQuestion = feature === 'aiQuestions';
    const limit = isAiQuestion
      ? settings.aiQuestionsPerDay
      : isAccount
        ? FREE_ACCOUNT_SAMPLE_EXERCISES_PER_DAY
        : settings.sampleExercisesPerDay;
    const label = isAiQuestion ? 'AI Tutor questions' : 'sample exercises';
    const date = usageDate(clock());
    const where = {
      identityHash_usageDate: {
        identityHash: hash,
        usageDate: date,
      },
    };

    await prisma.guestUsage.upsert({
      where,
      update: {},
      create: {
        identityHash: hash,
        usageDate: date,
      },
    });
    const updated = await prisma.guestUsage.updateMany({
      where: {
        identityHash: hash,
        usageDate: date,
        [feature]: { lt: limit },
      },
      data: { [feature]: { increment: 1 } },
    });
    if (updated.count !== 1) {
      throw new HttpError(
        429,
        isAccount
          ? `You have reached today's free-account limit for ${label}. Unlock full access to continue.`
          : `You have used today's guest limit for ${label}. Create an account to continue learning.`,
        {
          code: isAccount ? 'PAID_ACCESS_LIMIT' : 'GUEST_DAILY_LIMIT',
          feature: isAiQuestion ? 'ai_tutor' : 'sample_exercise',
          dailyLimit: limit,
          resetsAt: nextResetAt(date),
        },
      );
    }

    const usage = await prisma.guestUsage.findUnique({ where });
    const used = usage[feature];
    return { used, limit, remaining: limit - used, resetsAt: nextResetAt(date) };
  }

  async function consume(installationId, feature) {
    return consumeWithHash(installationHash(installationId), feature);
  }

  async function consumeAccount(accountId, feature) {
    if (typeof accountId !== 'string' || accountId.length === 0) {
      throw new HttpError(400, 'A valid account ID is required.');
    }
    const hash = crypto.createHash('sha256')
      .update(`account:${accountId}`)
      .digest('hex');
    return consumeWithHash(hash, feature, { isAccount: true });
  }

  return {
    getSettings,
    setSettings,
    consumeAiQuestion: (installationId) =>
      consume(installationId, 'aiQuestions'),
    consumeSampleExercise: (installationId) =>
      consume(installationId, 'sampleExercises'),
    consumeAccountAiQuestion: (accountId) =>
      consumeAccount(accountId, 'aiQuestions'),
    consumeAccountSampleExercise: (accountId) =>
      consumeAccount(accountId, 'sampleExercises'),
  };
}

module.exports = {
  createGuestAccessService,
  DEFAULT_GUEST_ACCESS_SETTINGS,
  FREE_ACCOUNT_SAMPLE_EXERCISES_PER_DAY,
  GUEST_ACCESS_SETTING_KEY,
  INSTALLATION_ID_PATTERN,
};
