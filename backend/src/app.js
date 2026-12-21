const express = require('express');
const cors = require('cors');
const helmet = require('helmet');
const { createAuthRouter, errorMiddleware } = require('./routes/auth.routes');
const { createLibraryRouter } = require('./routes/library.routes');
const { createQuestionRouter } = require('./routes/questions.routes');
const { createAdminRouter } = require('./routes/admin.routes');
const { createGuestRouter } = require('./routes/guest.routes');
const { HttpError } = require('./errors/http-error');

function createApp({
  authService,
  questionSearchService,
  questionLibraryService,
  questionAnswerService,
  aiChatService,
  studyMaterialService,
  adminService,
  paymentService,
  notifyPaymentApproved,
  guestAccessService,
  corsOrigins = [],
  isProduction = false,
}) {
  const app = express();
  app.disable('x-powered-by');
  if (isProduction) {
    // cPanel Passenger places one trusted reverse proxy in front of Express.
    app.set('trust proxy', 1);
  }
  app.use(helmet());
  app.use(cors({
    origin(origin, callback) {
      if (
        !origin ||
        (!isProduction && corsOrigins.length === 0) ||
        corsOrigins.includes(origin)
      ) {
        callback(null, true);
        return;
      }
      callback(null, false);
    },
  }));
  app.post(
    '/api/v1/webhooks/verify-et',
    express.raw({ type: 'application/json', limit: '32kb' }),
    async (req, res, next) => {
      try {
        if (!paymentService) {
          res.sendStatus(404);
          return;
        }
        const approval = await paymentService.handleVerifyEtWebhook({
          rawBody: req.body,
          timestamp: req.get('x-webhook-timestamp'),
          signature: req.get('x-webhook-signature'),
          isTest: req.get('x-webhook-test') === 'true',
        });
        if (approval?.approved && approval.telegramUserId) {
          await notifyPaymentApproved?.(approval.telegramUserId, {
            verified: true,
          });
        }
        res.sendStatus(204);
      } catch (error) {
        next(
          Number.isInteger(error.status)
            ? new HttpError(error.status, error.message)
            : error,
        );
      }
    },
  );
  app.use(express.json({ limit: '2mb' }));
  app.get('/health', (req, res) => {
    res.json({ status: 'ok' });
  });
  app.use(
    '/api/v1/auth',
    createAuthRouter({ authService, paymentService }),
  );
  if (guestAccessService) {
    app.use(
      '/api/v1/guest',
      createGuestRouter({ authService, guestAccessService }),
    );
  }
  if (studyMaterialService) {
    app.use(
      '/api/v1/library',
      createLibraryRouter({
        authService,
        studyMaterialService,
        guestAccessService,
      }),
    );
  }
  if (adminService) {
    app.use(
      '/api/v1/admin',
      createAdminRouter({
        authService,
        adminService,
        paymentService,
        guestAccessService,
      }),
    );
  }
  if (questionSearchService) {
    app.use(
      '/api/v1/questions',
      createQuestionRouter({
        authService,
        questionSearchService,
        questionLibraryService,
        questionAnswerService,
        aiChatService,
        guestAccessService,
        paymentService,
      }),
    );
  }
  app.use((req, res) => {
    res.status(404).json({ success: false, message: 'Route not found.' });
  });
  app.use(errorMiddleware);
  return app;
}

module.exports = { createApp };
