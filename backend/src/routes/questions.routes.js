const express = require('express');
const rateLimit = require('express-rate-limit');
const { body, query, validationResult } = require('express-validator');
const {
  createAuthMiddleware,
  createGuestOrAuthMiddleware,
} = require('../middleware/auth.middleware');

function createQuestionRouter({
  authService,
  questionSearchService,
  questionLibraryService,
  questionAnswerService,
  aiChatService,
  guestAccessService,
  paymentService,
}) {
  const router = express.Router();
  const requireAuth = createAuthMiddleware(authService);
  const requireGuestOrAuth = guestAccessService
    ? createGuestOrAuthMiddleware(authService)
    : requireAuth;
  const searchRateLimit = rateLimit({
    windowMs: 60 * 1000,
    limit: 30,
    keyGenerator: (req) => req.auth.user.id,
    standardHeaders: 'draft-7',
    legacyHeaders: false,
    message: {
      success: false,
      message: 'Too many question searches. Please try again later.',
    },
  });
  const guestSearchRateLimit = rateLimit({
    windowMs: 60 * 1000,
    limit: 30,
    standardHeaders: 'draft-7',
    legacyHeaders: false,
    message: {
      success: false,
      message: 'Too many question searches. Please try again later.',
    },
  });
  const selectedSearchRateLimit = (req, res, next) => {
    const limiter = req.auth ? searchRateLimit : guestSearchRateLimit;
    limiter(req, res, next);
  };
  const askRateLimit = rateLimit({
    windowMs: 60 * 1000,
    limit: 10,
    keyGenerator: (req) => req.auth.user.id,
    standardHeaders: 'draft-7',
    legacyHeaders: false,
    message: {
      success: false,
      message: 'Too many AI questions. Please try again later.',
    },
  });
  const guestAskRateLimit = rateLimit({
    windowMs: 60 * 1000,
    limit: 10,
    standardHeaders: 'draft-7',
    legacyHeaders: false,
    message: {
      success: false,
      message: 'Too many guest AI questions. Please try again later.',
    },
  });
  const selectedAskRateLimit = (req, res, next) => {
    const limiter = req.auth ? askRateLimit : guestAskRateLimit;
    limiter(req, res, next);
  };
  const chatSyncRateLimit = rateLimit({
    windowMs: 60 * 1000,
    limit: 5,
    keyGenerator: (req) => req.auth.user.id,
    standardHeaders: 'draft-7',
    legacyHeaders: false,
    message: {
      success: false,
      message: 'Too many chat-history sync requests. Please try again later.',
    },
  });

  if (aiChatService) {
    router.post(
      '/chats/sync',
      requireAuth,
      chatSyncRateLimit,
      body('chats').isArray({ max: 100 }),
      body('deletedConversationIds').optional().isArray({ max: 100 }),
      body('deletedConversationIds.*').optional().isUUID(),
      body('chats.*.conversation.id').isUUID(),
      body('chats.*.conversation.title').isString().isLength({ min: 1, max: 160 }),
      body('chats.*.conversation.createdAt').isISO8601(),
      body('chats.*.conversation.updatedAt').isISO8601(),
      body('chats.*.messages').isArray({ max: 1000 }),
      body('chats.*.messages.*.id').isUUID(),
      body('chats.*.messages.*.role').isIn(['user', 'assistant']),
      body('chats.*.messages.*.content').isString().trim().isLength({ min: 1, max: 12000 }),
      body('chats.*.messages.*.createdAt').isISO8601(),
      body('chats.*.messages.*.citations').optional().isArray(),
      (req, res, next) => {
        const validation = validationResult(req);
        if (!validation.isEmpty()) {
          res.status(400).json({
            success: false,
            message: 'Please check the chat-history data before syncing.',
            errors: validation.array().map(({ path, msg }) => ({ field: path, message: msg })),
          });
          return;
        }
        next();
      },
      async (req, res, next) => {
        try {
          const result = await aiChatService.sync({
            userId: req.auth.user.id,
            chats: req.body.chats,
            ...(req.body.deletedConversationIds === undefined
              ? {}
              : { deletedConversationIds: req.body.deletedConversationIds }),
          });
          res.json({ success: true, data: result });
        } catch (error) {
          next(error);
        }
      },
    );
  }

  router.post(
    '/ask',
    requireGuestOrAuth,
    selectedAskRateLimit,
    body('query').isString().trim().isLength({ min: 2, max: 4000 }),
    body('subject').optional({ nullable: true }).isString().trim().isLength({ min: 1, max: 100 }),
    body('year').optional({ nullable: true }).isInt({ min: 1900, max: 2100 }).toInt(),
    body('history').optional().isArray({ max: 12 }),
    body('history.*.role').isIn(['user', 'assistant']),
    body('history.*.content').isString().trim().isLength({ min: 1, max: 4000 }),
    body('history.*.citations').optional().isArray({ max: 6 }),
    body('history.*.citations.*.questionId').optional().isUUID(),
    (req, res, next) => {
      const validation = validationResult(req);
      if (!validation.isEmpty()) {
        res.status(400).json({
          success: false,
          message: 'Ask a question up to 4,000 characters and check the optional filters.',
          errors: validation.array().map(({ path, msg }) => ({ field: path, message: msg })),
        });
        return;
      }
      next();
    },
    async (req, res, next) => {
      try {
        const isLimitedAccount =
          req.auth?.user.paymentRequired &&
          req.auth.user.hasPaidAccess !== true;
        const usageLimit = req.guestInstallationId
          ? await guestAccessService.consumeAiQuestion(
              req.guestInstallationId,
            )
          : isLimitedAccount
            ? await guestAccessService.consumeAccountAiQuestion(
                req.auth.user.id,
              )
            : null;
        const result = await questionAnswerService.answer(req.body);
        res.json({
          success: true,
          data: {
            ...result,
            ...(usageLimit ? { guestUsage: usageLimit } : {}),
          },
        });
      } catch (error) {
        next(error);
      }
    },
  );

  router.get(
    '/library',
    requireGuestOrAuth,
    query('cursor').optional().isUUID(),
    query('limit').optional().isInt({ min: 1, max: 200 }).toInt(),
    (req, res, next) => {
      const validation = validationResult(req);
      if (!validation.isEmpty()) {
        res.status(400).json({
          success: false,
          message: 'Please check the question-library cursor and page size.',
          errors: validation.array().map(({ path, msg }) => ({ field: path, message: msg })),
        });
        return;
      }
      next();
    },
    async (req, res, next) => {
      try {
        if (req.guestInstallationId) {
          res.status(403).json({
            success: false,
            message: 'Create an account or sign in to sync the question bank.',
          });
          return;
        }
        const result = await questionLibraryService.listPage({
          cursor: req.query.cursor || null,
          limit: req.query.limit || 100,
        });
        res.json({ success: true, data: result });
      } catch (error) {
        next(error);
      }
    },
  );

  router.post(
    '/search',
    requireGuestOrAuth,
    selectedSearchRateLimit,
    body('query').isString().trim().isLength({ min: 2, max: 300 }),
    body('subject').optional({ nullable: true }).isString().trim().isLength({ min: 1, max: 100 }),
    body('year').optional({ nullable: true }).isInt({ min: 1900, max: 2100 }).toInt(),
    body('grade').optional({ nullable: true }).isString().trim().isLength({ min: 1, max: 40 }),
    body('topic').optional({ nullable: true }).isString().trim().isLength({ min: 1, max: 120 }),
    body('limit').optional().isInt({ min: 1, max: 10 }).toInt(),
    (req, res, next) => {
      const validation = validationResult(req);
      if (!validation.isEmpty()) {
        res.status(400).json({
          success: false,
          message: 'Please check the question search filters.',
          errors: validation.array().map(({ path, msg }) => ({ field: path, message: msg })),
        });
        return;
      }
      next();
    },
    async (req, res, next) => {
      try {
        const isLimitedAccount =
          req.auth?.user.paymentRequired &&
          req.auth.user.hasPaidAccess !== true;
        let searchInput = req.body;
        if (req.guestInstallationId || isLimitedAccount) {
          const settings = await guestAccessService.getSettings();
          if (req.guestInstallationId && !settings.enabled) {
            res.status(403).json({
              success: false,
              message: 'Guest access is currently unavailable.',
            });
            return;
          }
          searchInput = {
            ...req.body,
            limit: Math.min(
              req.body.limit || settings.practiceQuestionLimit,
              settings.practiceQuestionLimit,
            ),
          };
        }
        const result = await questionSearchService.search(searchInput);
        res.json({ success: true, data: result });
      } catch (error) {
        next(error);
      }
    },
  );
  return router;
}

module.exports = { createQuestionRouter };
