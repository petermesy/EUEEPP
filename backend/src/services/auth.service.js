const crypto = require('node:crypto');
const bcrypt = require('bcryptjs');
const jwt = require('jsonwebtoken');
const { HttpError } = require('../errors/http-error');

const OTP_PURPOSE = Object.freeze({
  EMAIL_VERIFICATION: 'EMAIL_VERIFICATION',
  PASSWORD_RESET: 'PASSWORD_RESET',
});

function hashOpaque(value) {
  return crypto.createHash('sha256').update(value).digest('hex');
}

function hashOtp(secret, userId, purpose, code) {
  return crypto
    .createHmac('sha256', secret)
    .update(`${userId}:${purpose}:${code}`)
    .digest('hex');
}

function safeEqualHex(left, right) {
  if (!/^[\da-f]{64}$/i.test(left) || !/^[\da-f]{64}$/i.test(right)) {
    return false;
  }
  return crypto.timingSafeEqual(Buffer.from(left, 'hex'), Buffer.from(right, 'hex'));
}

function createAuthService({
  prisma,
  emailService,
  config,
  paymentService,
  clock = () => new Date(),
}) {
  function publicUser(user, { paymentRequired = false } = {}) {
    return {
      id: user.id,
      name: user.name,
      phone: user.phone,
      email: user.email,
      role: user.role,
      hasPaidAccess: user.hasPaidAccess === true,
      paymentRequired,
    };
  }

  function createAccessToken(user, sessionId) {
    return jwt.sign(
      { role: user.role, sid: sessionId },
      config.accessSecret,
      {
        subject: user.id,
        expiresIn: config.accessTtl,
        issuer: 'euee-prep-api',
        audience: 'euee-prep-app',
      },
    );
  }

  async function createSession(user) {
    const refreshToken = crypto.randomBytes(48).toString('base64url');
    const expiresAt = new Date(
      clock().getTime() + config.refreshTokenDays * 24 * 60 * 60 * 1000,
    );
    const sessionId = await prisma.$transaction(async (transaction) => {
      await transaction.authSession.updateMany({
        where: { userId: user.id, revokedAt: null },
        data: { revokedAt: clock() },
      });
      const session = await transaction.authSession.create({
        data: {
          userId: user.id,
          refreshHash: hashOpaque(refreshToken),
          expiresAt,
        },
      });
      return session.id;
    });
    const paymentRequired = await (paymentService?.isRequired() ?? false);
    return {
      accessToken: createAccessToken(user, sessionId),
      refreshToken,
      refreshTokenExpiresAt: expiresAt.toISOString(),
      user: publicUser(user, { paymentRequired }),
    };
  }

  async function issueOtp(user, purpose, { isResend = false } = {}) {
    const now = clock();
    const recent = await prisma.otpChallenge.findFirst({
      where: {
        userId: user.id,
        purpose,
        createdAt: { gt: new Date(now.getTime() - 60 * 60 * 1000) },
      },
      orderBy: { createdAt: 'desc' },
    });
    const current = await prisma.otpChallenge.findFirst({
      where: {
        userId: user.id,
        purpose,
        consumedAt: null,
        verifiedAt: null,
        expiresAt: { gt: now },
      },
      orderBy: { createdAt: 'desc' },
    });
    if (isResend && current) {
      const elapsedSeconds = (now.getTime() - current.lastSentAt.getTime()) / 1000;
      if (elapsedSeconds < config.otpResendCooldownSeconds) {
        throw new HttpError(429, 'Please wait before requesting another code.');
      }
    }
    if (
      isResend &&
      recent &&
      recent.createdAt > new Date(now.getTime() - 60 * 60 * 1000) &&
      recent.resendCount >= config.otpMaxResendsPerHour
    ) {
        throw new HttpError(429, 'The code resend limit has been reached.');
    }

    const code = crypto.randomInt(0, 1000000).toString().padStart(6, '0');
    const otpHash = hashOtp(config.otpSecret, user.id, purpose, code);
    const expiresAt = new Date(now.getTime() + config.otpTtlMinutes * 60 * 1000);
    const challenge = await prisma.otpChallenge.create({
      data: {
        userId: user.id,
        purpose,
        otpHash,
        expiresAt,
        lastSentAt: now,
        resendCount: isResend && recent ? recent.resendCount + 1 : 0,
      },
    });

    try {
      await emailService.sendOtp({
        to: user.email,
        code,
        purpose,
        expiresInMinutes: config.otpTtlMinutes,
      });
    } catch (error) {
      await prisma.otpChallenge.update({
        where: { id: challenge.id },
        data: { consumedAt: now },
      });
      throw error;
    }
  }

  async function verifyOtp(user, purpose, code, { consume = true } = {}) {
    const now = clock();
    const challenge = await prisma.otpChallenge.findFirst({
      where: {
        userId: user.id,
        purpose,
        consumedAt: null,
        expiresAt: { gt: now },
      },
      orderBy: { createdAt: 'desc' },
    });
    if (!challenge || challenge.attempts >= config.otpMaxAttempts) {
      throw new HttpError(400, 'The code is invalid or has expired.');
    }

    const matches = safeEqualHex(
      hashOtp(config.otpSecret, user.id, purpose, String(code)),
      challenge.otpHash,
    );
    if (!matches) {
      const update = await prisma.otpChallenge.updateMany({
        where: {
          id: challenge.id,
          consumedAt: null,
          attempts: { lt: config.otpMaxAttempts },
        },
        data: {
          attempts: { increment: 1 },
          ...(challenge.attempts + 1 >= config.otpMaxAttempts
            ? { consumedAt: now }
            : {}),
        },
      });
      if (update.count !== 1) {
        throw new HttpError(400, 'The code is invalid or has expired.');
      }
      throw new HttpError(400, 'The code is invalid or has expired.');
    }

    const consumed = await prisma.otpChallenge.updateMany({
      where: {
        id: challenge.id,
        consumedAt: null,
        expiresAt: { gt: now },
      },
      data: consume ? { consumedAt: now } : { verifiedAt: now },
    });
    if (consumed.count !== 1) {
      throw new HttpError(400, 'The code is invalid or has expired.');
    }
    return challenge;
  }

  async function register(input) {
    const phone = input.phone.trim();
    const email = input.email.trim().toLowerCase();
    const existing = await prisma.user.findFirst({
      where: { OR: [{ phone }, { email }] },
      select: { phone: true, email: true },
    });
    if (existing) {
      if (existing.phone === phone) {
        throw new HttpError(409, 'Phone number is already registered.');
      }
      throw new HttpError(409, 'Email address is already registered.');
    }

    const passwordHash = await bcrypt.hash(input.password, 12);
    let user;
    try {
      user = await prisma.user.create({
        data: {
          name: input.name.trim(),
          phone,
          email,
          address: input.address.trim(),
          school: input.school.trim(),
          passwordHash,
        },
      });
    } catch (error) {
      if (error.code === 'P2002') {
        throw new HttpError(409, 'Phone number or email address is already registered.');
      }
      throw error;
    }

    let deliveryPending = false;
    try {
      await issueOtp(user, OTP_PURPOSE.EMAIL_VERIFICATION);
    } catch (error) {
      if (!(error instanceof HttpError) || error.status !== 503) throw error;
      deliveryPending = true;
      process.stderr.write(`${JSON.stringify({
        level: 'error',
        message: 'Initial email verification code delivery failed',
        error: error.name,
      })}\n`);
    }
    return {
      user: publicUser(user),
      verificationRequired: true,
      deliveryPending,
    };
  }

  async function verifyEmail({ email, otp }) {
    const user = await prisma.user.findUnique({
      where: { email: email.trim().toLowerCase() },
    });
    if (!user || user.status !== 'PENDING_EMAIL_VERIFICATION') {
      throw new HttpError(400, 'The code is invalid or has expired.');
    }
    await verifyOtp(user, OTP_PURPOSE.EMAIL_VERIFICATION, otp);
    const updatedUser = await prisma.user.update({
      where: { id: user.id },
      data: { status: 'ACTIVE' },
    });
    return createSession(updatedUser);
  }

  async function resendEmailOtp({ email }) {
    const user = await prisma.user.findUnique({
      where: { email: email.trim().toLowerCase() },
    });
    if (!user || user.status !== 'PENDING_EMAIL_VERIFICATION') {
      return { message: 'If the account can receive a code, one has been sent.' };
    }
    try {
      await issueOtp(user, OTP_PURPOSE.EMAIL_VERIFICATION, { isResend: true });
    } catch (error) {
      if (!(error instanceof HttpError) || error.status !== 429) {
        process.stderr.write(`${JSON.stringify({
          level: 'error',
          message: 'Email verification code delivery failed',
          error: error?.name || 'Error',
        })}\n`);
      }
    }
    return { message: 'If the account can receive a code, one has been sent.' };
  }

  async function login({ phone, password }) {
    const user = await prisma.user.findUnique({ where: { phone: phone.trim() } });
    const passwordMatches = user
      ? await bcrypt.compare(password, user.passwordHash)
      : await bcrypt.compare(
        password,
        '$2a$12$R9h/cIPz0gi.URNNX3kh2OPST9/PgBkqquzi.Ss7KIUgO2t0jWMUW',
      );
    if (!user || !passwordMatches) {
      throw new HttpError(401, 'Phone number or password is incorrect.');
    }
    if (user.status === 'PENDING_EMAIL_VERIFICATION') {
      throw new HttpError(403, 'Verify your email address before signing in.');
    }
    if (user.status === 'PENDING_PAYMENT') {
      await prisma.user.updateMany({
        where: { id: user.id, status: 'PENDING_PAYMENT' },
        data: { status: 'ACTIVE' },
      });
      user.status = 'ACTIVE';
    }
    if (user.status === 'PENDING_ADMIN_APPROVAL') {
      throw new HttpError(403, 'Your account is awaiting administrator approval.');
    }
    if (user.status !== 'ACTIVE') {
      throw new HttpError(403, 'This account is not permitted to sign in.');
    }
    return createSession(user);
  }

  async function refresh({ refreshToken }) {
    const refreshHash = hashOpaque(refreshToken);
    const current = await prisma.authSession.findUnique({
      where: { refreshHash },
      include: { user: true },
    });
    if (
      !current ||
      current.revokedAt ||
      current.expiresAt <= clock() ||
      current.user.status !== 'ACTIVE'
    ) {
      throw new HttpError(401, 'Your session has expired. Please sign in again.');
    }

    const newRefreshToken = crypto.randomBytes(48).toString('base64url');
    const expiresAt = new Date(
      clock().getTime() + config.refreshTokenDays * 24 * 60 * 60 * 1000,
    );
    return prisma.$transaction(async (transaction) => {
      const revoked = await transaction.authSession.updateMany({
        where: {
          id: current.id,
          revokedAt: null,
          refreshHash,
          expiresAt: { gt: clock() },
        },
        data: { revokedAt: clock() },
      });
      if (revoked.count !== 1) {
        throw new HttpError(401, 'Your session has expired. Please sign in again.');
      }
      const session = await transaction.authSession.create({
        data: {
          userId: current.userId,
          refreshHash: hashOpaque(newRefreshToken),
          expiresAt,
        },
      });
      return {
        accessToken: createAccessToken(current.user, session.id),
        refreshToken: newRefreshToken,
        refreshTokenExpiresAt: expiresAt.toISOString(),
        user: publicUser(current.user),
      };
    });
  }

  async function logout({ refreshToken, userId, sessionId }) {
    await prisma.authSession.updateMany({
      where: {
        userId,
        revokedAt: null,
        ...(refreshToken
          ? { refreshHash: hashOpaque(refreshToken) }
          : { id: sessionId }),
      },
      data: { revokedAt: clock() },
    });
    return { message: 'Signed out.' };
  }

  async function forgotPassword({ phone }) {
    const user = await prisma.user.findUnique({ where: { phone: phone.trim() } });
    if (user && user.status === 'ACTIVE') {
      try {
        await issueOtp(user, OTP_PURPOSE.PASSWORD_RESET, { isResend: true });
      } catch (error) {
        if (!(error instanceof HttpError) || error.status !== 429) {
          process.stderr.write(`${JSON.stringify({
            level: 'error',
            message: 'Password recovery code delivery failed',
            error: error?.name || 'Error',
          })}\n`);
        }
      }
    }
    return {
      message: 'If an active account matches that phone number, a reset code has been sent to its registered email.',
    };
  }

  async function verifyResetOtp({ phone, otp }) {
    const user = await prisma.user.findUnique({ where: { phone: phone.trim() } });
    if (!user || user.status !== 'ACTIVE') {
      throw new HttpError(400, 'The code is invalid or has expired.');
    }
    await verifyOtp(user, OTP_PURPOSE.PASSWORD_RESET, otp, { consume: false });
    return { verified: true };
  }

  async function resetPassword({ phone, otp, password }) {
    const user = await prisma.user.findUnique({ where: { phone: phone.trim() } });
    if (!user || user.status !== 'ACTIVE') {
      throw new HttpError(400, 'The code is invalid or has expired.');
    }
    await verifyOtp(user, OTP_PURPOSE.PASSWORD_RESET, otp);
    const passwordHash = await bcrypt.hash(password, 12);
    await prisma.$transaction([
      prisma.user.update({
        where: { id: user.id },
        data: { passwordHash },
      }),
      prisma.authSession.updateMany({
        where: { userId: user.id, revokedAt: null },
        data: { revokedAt: clock() },
      }),
      prisma.otpChallenge.updateMany({
        where: {
          userId: user.id,
          purpose: OTP_PURPOSE.PASSWORD_RESET,
          consumedAt: null,
        },
        data: { consumedAt: clock() },
      }),
    ]);
    return { message: 'Password updated. Sign in with your new password.' };
  }

  async function authenticateAccessToken(token) {
    let claims;
    try {
      claims = jwt.verify(token, config.accessSecret, {
        issuer: 'euee-prep-api',
        audience: 'euee-prep-app',
      });
    } catch {
      throw new HttpError(401, 'Authentication is required.');
    }
    if (!claims || typeof claims !== 'object' || !claims.sub || !claims.sid) {
      throw new HttpError(401, 'Authentication is required.');
    }
    const session = await prisma.authSession.findUnique({
      where: { id: claims.sid },
      include: { user: true },
    });
    if (
      !session ||
      session.userId !== claims.sub ||
      session.revokedAt ||
      session.expiresAt <= clock() ||
      session.user.status !== 'ACTIVE'
    ) {
      throw new HttpError(401, 'Authentication is required.');
    }
    const paymentRequired = await (paymentService?.isRequired() ?? false);
    return {
      user: publicUser(session.user, { paymentRequired }),
      sessionId: session.id,
    };
  }

  async function getMe(userId) {
    const user = await prisma.user.findUnique({ where: { id: userId } });
    if (!user || user.status !== 'ACTIVE') {
      throw new HttpError(401, 'Authentication is required.');
    }
    const paymentRequired = await (paymentService?.isRequired() ?? false);
    return publicUser(user, { paymentRequired });
  }

  return {
    register,
    verifyEmail,
    resendEmailOtp,
    login,
    refresh,
    logout,
    forgotPassword,
    verifyResetOtp,
    resetPassword,
    authenticateAccessToken,
    getMe,
  };
}

module.exports = { createAuthService, OTP_PURPOSE };
