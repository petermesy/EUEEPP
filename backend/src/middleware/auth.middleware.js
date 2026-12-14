const { HttpError } = require('../errors/http-error');
const { INSTALLATION_ID_PATTERN } =
  require('../services/guest-access.service');

function createAuthMiddleware(authService) {
  return async function requireAuth(req, res, next) {
    const header = req.get('authorization') || '';
    const [scheme, token] = header.split(' ');
    if (scheme !== 'Bearer' || !token) {
      res.status(401).json({
        success: false,
        message: 'Authentication is required.',
      });
      return;
    }

    try {
      req.auth = await authService.authenticateAccessToken(token);
      next();
    } catch (error) {
      next(error);
    }
  };
}

function createGuestOrAuthMiddleware(authService) {
  const requireAuth = createAuthMiddleware(authService);
  return function requireGuestOrAuth(req, res, next) {
    const authorization = req.get('authorization');
    if (authorization) return requireAuth(req, res, next);

    const installationId = req.get('x-guest-id');
    if (!INSTALLATION_ID_PATTERN.test(installationId || '')) {
      next(new HttpError(401, 'Authentication or a guest installation ID is required.'));
      return;
    }
    req.guestInstallationId = installationId;
    next();
  };
}

module.exports = { createAuthMiddleware, createGuestOrAuthMiddleware };
