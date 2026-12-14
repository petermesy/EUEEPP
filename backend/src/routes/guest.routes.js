const express = require('express');
const { createGuestOrAuthMiddleware } =
  require('../middleware/auth.middleware');

function createGuestRouter({ authService, guestAccessService }) {
  const router = express.Router();
  const requireGuest = createGuestOrAuthMiddleware(authService);

  router.get('/access-settings', async (req, res, next) => {
    try {
      res.json({
        success: true,
        data: await guestAccessService.getSettings(),
      });
    } catch (error) {
      next(error);
    }
  });

  router.post('/sample-exercise', requireGuest, async (req, res, next) => {
    try {
      const isLimitedAccount =
        req.auth?.user.paymentRequired &&
        req.auth.user.hasPaidAccess !== true;
      const usage = req.guestInstallationId
        ? await guestAccessService.consumeSampleExercise(
            req.guestInstallationId,
          )
        : isLimitedAccount
          ? await guestAccessService.consumeAccountSampleExercise(
              req.auth.user.id,
            )
          : null;
      res.json({ success: true, data: usage });
    } catch (error) {
      next(error);
    }
  });

  return router;
}

module.exports = { createGuestRouter };
