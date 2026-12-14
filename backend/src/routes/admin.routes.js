const express = require('express');
const path = require('node:path');
const { HttpError } = require('../errors/http-error');
const { createAuthMiddleware } = require('../middleware/auth.middleware');

const MAX_PDF_BYTES = 100 * 1024 * 1024;
const TEXTBOOK_SUBJECTS = new Set([
  'Biology',
  'Chemistry',
  'English',
  'Mathematics',
  'Physics',
]);

function decodeHeader(value, fieldName) {
  if (!value) return '';
  try {
    return decodeURIComponent(value);
  } catch {
    throw new HttpError(400, `${fieldName} is invalid.`);
  }
}

function createAdminRouter({
  authService,
  adminService,
  paymentService,
  guestAccessService,
}) {
  const router = express.Router();
  const requireAuth = createAuthMiddleware(authService);
  const requireAdmin = (req, res, next) => {
    if (req.auth.user.role !== 'ADMIN') {
      res.status(403).json({
        success: false,
        message: 'Only administrators can change payment settings.',
      });
      return;
    }
    next();
  };
  const acceptUploads = express.raw({
    type: '*/*',
    limit: MAX_PDF_BYTES,
  });
  const requireContentManager = (req, res, next) => {
    if (!['ADMIN', 'CONTENT_MANAGER'].includes(req.auth.user.role)) {
      res.status(403).json({
        success: false,
        message: 'You are not allowed to upload study materials.',
      });
      return;
    }
    next();
  };

  router.get(
    '/payment-settings',
    requireAuth,
    requireAdmin,
    async (req, res, next) => {
      try {
        res.json({ success: true, data: await paymentService.getSettings() });
      } catch (error) {
        next(error);
      }
    },
  );

  router.put(
    '/payment-settings',
    requireAuth,
    requireAdmin,
    async (req, res, next) => {
      try {
        if (typeof req.body?.paymentRequired !== 'boolean') {
          throw new HttpError(400, 'paymentRequired must be a boolean.');
        }
        const settings = await paymentService.setRequired(
          req.body.paymentRequired,
        );
        res.json({ success: true, data: settings });
      } catch (error) {
        next(error);
      }
    },
  );

  if (guestAccessService) {
    router.get(
      '/guest-access-settings',
      requireAuth,
      requireAdmin,
      async (req, res, next) => {
        try {
          res.json({
            success: true,
            data: await guestAccessService.getSettings(),
          });
        } catch (error) {
          next(error);
        }
      },
    );

    router.put(
      '/guest-access-settings',
      requireAuth,
      requireAdmin,
      async (req, res, next) => {
        try {
          const settings = await guestAccessService.setSettings(req.body);
          res.json({ success: true, data: settings });
        } catch (error) {
          next(error);
        }
      },
    );
  }

  router.post(
    '/materials',
    requireAuth,
    requireContentManager,
    acceptUploads,
    async (req, res, next) => {
      try {
        if (!req.is('application/pdf')) {
          throw new HttpError(415, 'Upload the file as a PDF.');
        }
        const title = decodeHeader(req.get('x-material-title'), 'Title').trim();
        const subject = decodeHeader(
          req.get('x-material-subject'),
          'Subject',
        ).trim();
        const grade = req.get('x-material-grade')?.trim() || '';
        const originalFileName = path
          .basename(decodeHeader(
            req.get('x-material-filename'),
            'Filename',
          ).replace(/\\/g, '/'))
          .trim();

        if (title.length < 2 || title.length > 200) {
          throw new HttpError(400, 'Title must be between 2 and 200 characters.');
        }
        if (
          req.get('x-material-type') &&
          req.get('x-material-type') !== 'TEXTBOOK'
        ) {
          throw new HttpError(400, 'This uploader only accepts textbooks.');
        }
        if (!TEXTBOOK_SUBJECTS.has(subject)) {
          throw new HttpError(400, 'Choose a valid textbook subject.');
        }
        if (!/^(9|10|11|12)$/.test(grade)) {
          throw new HttpError(400, 'Textbooks must have a grade from 9 to 12.');
        }
        if (req.get('x-material-year')?.trim()) {
          throw new HttpError(400, 'Textbooks do not use an exam year.');
        }
        if (
          originalFileName.length > 255 ||
          !/\.pdf$/i.test(originalFileName)
        ) {
          throw new HttpError(400, 'Choose a PDF file.');
        }
        if (
          !Buffer.isBuffer(req.body) ||
          req.body.length === 0 ||
          !req.body.subarray(0, 5).equals(Buffer.from('%PDF-'))
        ) {
          throw new HttpError(400, 'The uploaded file is not a valid PDF.');
        }

        const material = await adminService.uploadMaterial({
          title,
          type: 'TEXTBOOK',
          subject,
          grade,
          examYear: null,
          buffer: req.body,
          originalFileName,
          mimeType: 'application/pdf',
          uploadedByUserId: req.auth.user.id,
        });
        res.status(201).json({
          success: true,
          data: {
            id: material.id,
            title: material.title,
            type: material.type,
            subject: material.subject,
            grade: material.grade,
            examYear: material.examYear,
            fileUrl: material.fileUrl,
            originalFileName: material.originalFileName,
            fileSizeBytes: material.fileSizeBytes,
          },
        });
      } catch (error) {
        next(error);
      }
    },
  );

  return router;
}

module.exports = { createAdminRouter, MAX_PDF_BYTES };
