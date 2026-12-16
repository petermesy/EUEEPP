const express = require('express');
const rateLimit = require('express-rate-limit');
const { body, validationResult } = require('express-validator');
const { HttpError } = require('../errors/http-error');
const { createAuthMiddleware } = require('../middleware/auth.middleware');

const ethiopianPhone = /^\+2519\d{8}$/;
const otpCode = /^\d{6}$/;

function normalizeLoginPhone(value) {
  const phone = value.trim().replace(/[\s()-]/g, '');
  if (/^09\d{8}$/.test(phone)) return `+251${phone.slice(1)}`;
  if (/^9\d{8}$/.test(phone)) return `+251${phone}`;
  return phone;
}

function validationMiddleware(req, res, next) {
  const result = validationResult(req);
  if (!result.isEmpty()) {
    res.status(400).json({
      success: false,
      message: 'Please check the submitted information.',
      errors: result.array().map(({ path, msg }) => ({ field: path, message: msg })),
    });
    return;
  }
  next();
}

function createAuthRouter({ authService, paymentService }) {
  const router = express.Router();
  const requireAuth = createAuthMiddleware(authService);
  const authRateLimit = rateLimit({
    windowMs: 15 * 60 * 1000,
    limit: 30,
    standardHeaders: 'draft-7',
    legacyHeaders: false,
    message: {
      success: false,
      message: 'Too many authentication requests. Please try again later.',
    },
  });
  router.use(authRateLimit);

  router.post(
    '/register',
    body('name').trim().isLength({ min: 2, max: 160 }),
    body('phone').trim().matches(ethiopianPhone),
    body('email').trim().isEmail().normalizeEmail(),
    body('address').trim().isLength({ min: 2, max: 300 }),
    body('school').trim().isLength({ min: 2, max: 200 }),
    body('password').isString().isLength({ min: 8, max: 128 }),
    validationMiddleware,
    async (req, res, next) => {
      try {
        const result = await authService.register(req.body);
        res.status(201).json({ success: true, data: result });
      } catch (error) {
        next(error);
      }
    },
  );

  router.post(
    '/verify-email',
    body('email').trim().isEmail().normalizeEmail(),
    body('otp').matches(otpCode),
    validationMiddleware,
    async (req, res, next) => {
      try {
        const result = await authService.verifyEmail(req.body);
        res.json({ success: true, data: result });
      } catch (error) {
        next(error);
      }
    },
  );

  router.post(
    '/resend-email-otp',
    body('email').trim().isEmail().normalizeEmail(),
    validationMiddleware,
    async (req, res, next) => {
      try {
        const result = await authService.resendEmailOtp(req.body);
        res.json({ success: true, data: result });
      } catch (error) {
        next(error);
      }
    },
  );

  router.post(
    '/login',
    body('phone').customSanitizer(normalizeLoginPhone).matches(ethiopianPhone),
    body('password').isString().isLength({ min: 1, max: 128 }),
    validationMiddleware,
    async (req, res, next) => {
      try {
        const result = await authService.login(req.body);
        res.json({ success: true, data: result });
      } catch (error) {
        next(error);
      }
    },
  );

  router.post(
    '/refresh',
    body('refreshToken').isString().isLength({ min: 32, max: 256 }),
    validationMiddleware,
    async (req, res, next) => {
      try {
        const result = await authService.refresh(req.body);
        res.json({ success: true, data: result });
      } catch (error) {
        next(error);
      }
    },
  );

  router.post('/logout', requireAuth, async (req, res, next) => {
    try {
      const result = await authService.logout({
        userId: req.auth.user.id,
        sessionId: req.auth.sessionId,
        refreshToken: req.body?.refreshToken,
      });
      res.json({ success: true, data: result });
    } catch (error) {
      next(error);
    }
  });

  router.get('/payment-request', requireAuth, async (req, res, next) => {
    try {
      if (!paymentService) {
        throw new HttpError(403, 'Paid access is not currently required.');
      }
      if (req.auth.user.hasPaidAccess) {
        res.json({
          success: true,
          data: {
            paymentRequired: false,
            payment: await paymentService.getPaymentRequest(
              req.auth.user.id,
              true,
            ),
          },
        });
        return;
      }
      if (!(await paymentService.isRequired())) {
        throw new HttpError(403, 'Paid access is not currently required.');
      }
      const payment = await paymentService.getPaymentRequest(req.auth.user.id);
      res.json({
        success: true,
        data: { paymentRequired: true, payment },
      });
    } catch (error) {
      next(error);
    }
  });

  router.post(
    '/payment-verification',
    requireAuth,
    body('bank').isIn(['cbe', 'telebirr']),
    body('reference').trim().isLength({ min: 3, max: 160 })
      .matches(/^[A-Za-z0-9._/-]+$/),
    validationMiddleware,
    async (req, res, next) => {
      try {
        if (!paymentService || !(await paymentService.isRequired())) {
          throw new HttpError(403, 'Paid access is not currently required.');
        }
        if (req.auth.user.hasPaidAccess) {
          throw new HttpError(409, 'This account already has full access.');
        }
        const payment = await paymentService.submitVerification({
          userId: req.auth.user.id,
          bank: req.body.bank,
          reference: req.body.reference,
        });
        res.json({ success: true, data: { payment } });
      } catch (error) {
        next(
          Number.isInteger(error.status)
            ? new HttpError(error.status, error.message)
            : error,
        );
      }
    },
  );

  router.post(
    '/forgot-password',
    body('phone').trim().matches(ethiopianPhone),
    validationMiddleware,
    async (req, res, next) => {
      try {
        const result = await authService.forgotPassword(req.body);
        res.json({ success: true, data: result });
      } catch (error) {
        next(error);
      }
    },
  );

  router.post(
    '/verify-reset-otp',
    body('phone').trim().matches(ethiopianPhone),
    body('otp').matches(otpCode),
    validationMiddleware,
    async (req, res, next) => {
      try {
        const result = await authService.verifyResetOtp(req.body);
        res.json({ success: true, data: result });
      } catch (error) {
        next(error);
      }
    },
  );

  router.post(
    '/reset-password',
    body('phone').trim().matches(ethiopianPhone),
    body('otp').matches(otpCode),
    body('password').isString().isLength({ min: 8, max: 128 }),
    validationMiddleware,
    async (req, res, next) => {
      try {
        const result = await authService.resetPassword(req.body);
        res.json({ success: true, data: result });
      } catch (error) {
        next(error);
      }
    },
  );

  router.get('/me', requireAuth, async (req, res, next) => {
    try {
      const user = await authService.getMe(req.auth.user.id);
      res.json({ success: true, data: user });
    } catch (error) {
      next(error);
    }
  });

  return router;
}

function errorMiddleware(error, req, res, next) {
  if (res.headersSent) {
    next(error);
    return;
  }
  if (error instanceof HttpError) {
    res.status(error.status).json({
      success: false,
      message: error.message,
      ...error.details,
    });
    return;
  }
  if (error.type === 'entity.too.large') {
    res.status(413).json({
      success: false,
      message: 'PDFs must be 100 MB or smaller.',
    });
    return;
  }
  process.stderr.write(`${JSON.stringify({
    level: 'error',
    message: 'Unhandled API error',
    error: error?.name || 'Error',
  })}\n`);
  res.status(500).json({
    success: false,
    message: 'An unexpected error occurred.',
  });
}

module.exports = { createAuthRouter, errorMiddleware };
