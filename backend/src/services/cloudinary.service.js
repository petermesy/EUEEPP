const crypto = require('node:crypto');
const path = require('node:path');
const { randomUUID } = require('node:crypto');
const { HttpError } = require('../errors/http-error');

function createCloudinaryUploader(config, fetchImpl = fetch) {
  return {
    async upload({ buffer, originalFileName, mimeType, resourceType }) {
      const { cloudName, apiKey, apiSecret, folder } = config;
      if (!cloudName || !apiKey || !apiSecret) {
        throw new HttpError(503, 'Cloudinary upload is not configured.');
      }

      const uploadType = resourceType || (mimeType.startsWith('image/') ? 'image' : 'raw');
      if (!['image', 'raw'].includes(uploadType)) {
        throw new Error('Unsupported Cloudinary resource type.');
      }
      const timestamp = Math.floor(Date.now() / 1000).toString();
      const imageExtensions = {
        'image/png': '.png',
        'image/jpeg': '.jpg',
        'image/webp': '.webp',
      };
      const safeExtension = path.extname(originalFileName).toLowerCase() ||
        imageExtensions[mimeType] ||
        '.pdf';
      const publicId = `${randomUUID()}${safeExtension}`;
      const accessMode = 'public';
      const signedParameters = {
        access_mode: accessMode,
        folder,
        public_id: publicId,
        timestamp,
      };
      const signatureInput = Object.keys(signedParameters)
        .sort()
        .map((key) => `${key}=${signedParameters[key]}`)
        .join('&');
      const signature = crypto
        .createHash('sha1')
        .update(`${signatureInput}${apiSecret}`)
        .digest('hex');
      const form = new FormData();
      form.append('access_mode', accessMode);
      form.append('api_key', apiKey);
      form.append('folder', folder);
      form.append('public_id', publicId);
      form.append('timestamp', timestamp);
      form.append('signature', signature);
      form.append('file', new Blob([buffer], { type: mimeType }), publicId);

      let response;
      try {
        response = await fetchImpl(
          `https://api.cloudinary.com/v1_1/${encodeURIComponent(cloudName)}/${uploadType}/upload`,
          { method: 'POST', body: form, signal: AbortSignal.timeout(300000) },
        );
      } catch {
        throw new HttpError(
          502,
          'Could not reach Cloudinary. Check the backend connection and try again.',
        );
      }
      if (!response.ok) {
        let result;
        try {
          result = await response.json();
        } catch {
          result = null;
        }
        const detail = typeof result?.error?.message === 'string'
          ? result.error.message.replace(/[\r\n]/g, ' ').slice(0, 300)
          : '';
        throw new HttpError(
          502,
          detail
            ? `Cloudinary rejected the upload: ${detail}`
            : `Cloudinary rejected the upload (HTTP ${response.status}).`,
        );
      }
      const result = await response.json();
      if (!result.secure_url || !result.public_id) {
        throw new HttpError(
          502,
          'Cloudinary returned an incomplete upload result. Please try again.',
        );
      }
      return { secureUrl: result.secure_url, publicId: result.public_id };
    },
    async destroy(publicId, resourceType = 'image') {
      const { cloudName, apiKey, apiSecret } = config;
      if (!cloudName || !apiKey || !apiSecret) {
        throw new Error('Cloudinary upload is not configured.');
      }
      if (!['image', 'raw'].includes(resourceType)) {
        throw new Error('Unsupported Cloudinary resource type.');
      }
      const timestamp = Math.floor(Date.now() / 1000).toString();
      const signatureInput = `public_id=${publicId}&timestamp=${timestamp}`;
      const signature = crypto
        .createHash('sha1')
        .update(`${signatureInput}${apiSecret}`)
        .digest('hex');
      const form = new FormData();
      form.append('api_key', apiKey);
      form.append('public_id', publicId);
      form.append('timestamp', timestamp);
      form.append('signature', signature);

      let response;
      try {
        response = await fetchImpl(
          `https://api.cloudinary.com/v1_1/${encodeURIComponent(cloudName)}/${resourceType}/destroy`,
          { method: 'POST', body: form, signal: AbortSignal.timeout(60000) },
        );
      } catch {
        throw new Error('Cloudinary cleanup could not be completed.');
      }
      if (!response.ok) throw new Error('Cloudinary cleanup was rejected.');
      const result = await response.json();
      if (result.result !== 'ok' && result.result !== 'not found') {
        throw new Error('Cloudinary cleanup was rejected.');
      }
    },
  };
}

module.exports = { createCloudinaryUploader };
