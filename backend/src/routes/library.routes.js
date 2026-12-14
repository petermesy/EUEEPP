const express = require('express');
const {
  createAuthMiddleware,
  createGuestOrAuthMiddleware,
} = require('../middleware/auth.middleware');

function createLibraryRouter({
  authService,
  studyMaterialService,
  guestAccessService,
}) {
  const router = express.Router();
  const requireAuth = createAuthMiddleware(authService);
  const requireGuestOrAuth = guestAccessService
    ? createGuestOrAuthMiddleware(authService)
    : requireAuth;

  router.get('/textbooks', requireGuestOrAuth, async (req, res, next) => {
    try {
      let result = await studyMaterialService.listTextbooks();
      const isLimitedAccount =
        req.auth?.user.paymentRequired &&
        req.auth.user.hasPaidAccess !== true;
      if (req.guestInstallationId || isLimitedAccount) {
        const settings = await guestAccessService.getSettings();
        if (req.guestInstallationId && !settings.enabled) {
          res.status(403).json({
            success: false,
            message: 'Guest access is currently unavailable.',
          });
          return;
        }
        result = {
          items: result.items.slice(0, settings.textbookPreviewCount),
          preview: true,
          previewPageLimit: settings.textbookPreviewPages,
          paymentRequired: isLimitedAccount,
        };
      }
      res.json({ success: true, data: result });
    } catch (error) {
      next(error);
    }
  });

  return router;
}

module.exports = { createLibraryRouter };
