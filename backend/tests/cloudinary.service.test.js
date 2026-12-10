const test = require('node:test');
const assert = require('node:assert/strict');
const { createCloudinaryUploader } = require('../src/services/cloudinary.service');

test('uploads documents with an API signature and returns Cloudinary metadata', async () => {
  let uploadedUrl;
  const uploader = createCloudinaryUploader(
    {
      cloudName: 'test-cloud',
      apiKey: 'test-key',
      apiSecret: 'test-secret',
      folder: 'euee-prep',
    },
    async (url, options) => {
      uploadedUrl = url;
      assert.equal(options.method, 'POST');
      assert.ok(options.body instanceof FormData);
      assert.ok(options.body.get('signature'));
      assert.equal(options.body.get('access_mode'), 'public');
      assert.equal(options.body.get('api_key'), 'test-key');
      assert.equal(options.body.get('folder'), 'euee-prep');
      return {
        ok: true,
        async json() {
          return {
            public_id: 'euee-prep/test.pdf',
            secure_url: 'https://res.cloudinary.com/test/raw/upload/test.pdf',
          };
        },
      };
    },
  );

  const result = await uploader.upload({
    buffer: Buffer.from('%PDF-1.7'),
    originalFileName: 'test.pdf',
    mimeType: 'application/pdf',
  });

  assert.match(uploadedUrl, /\/test-cloud\/raw\/upload$/);
  assert.equal(result.publicId, 'euee-prep/test.pdf');
  assert.match(result.secureUrl, /^https:/);
});

test('does not attempt uploads without Cloudinary credentials', async () => {
  const uploader = createCloudinaryUploader({});

  await assert.rejects(
    uploader.upload({
      buffer: Buffer.from('text'),
      originalFileName: 'questions.txt',
      mimeType: 'text/plain',
    }),
    /Cloudinary upload is not configured/,
  );
});

test('surfaces Cloudinary rejection details without returning a generic server error', async () => {
  const uploader = createCloudinaryUploader(
    {
      cloudName: 'test-cloud',
      apiKey: 'test-key',
      apiSecret: 'test-secret',
      folder: 'euee-prep',
    },
    async () => ({
      ok: false,
      status: 400,
      async json() {
        return { error: { message: 'File size exceeds the account limit.' } };
      },
    }),
  );

  await assert.rejects(
    uploader.upload({
      buffer: Buffer.from('%PDF-1.7'),
      originalFileName: 'test.pdf',
      mimeType: 'application/pdf',
    }),
    /Cloudinary rejected the upload: File size exceeds the account limit/,
  );
});

test('uploads PNGs using Cloudinary image storage', async () => {
  let uploadUrl;
  const uploader = createCloudinaryUploader(
    {
      cloudName: 'test-cloud',
      apiKey: 'test-key',
      apiSecret: 'test-secret',
      folder: 'euee-prep/questions',
    },
    async (url, options) => {
      uploadUrl = url;
      assert.equal(options.body.get('file').type, 'image/png');
      return {
        ok: true,
        async json() {
          return {
            public_id: 'euee-prep/questions/question.png',
            secure_url: 'https://res.cloudinary.com/test/image/upload/question.png',
          };
        },
      };
    },
  );

  const uploaded = await uploader.upload({
    buffer: Buffer.from('png'),
    originalFileName: 'question.png',
    mimeType: 'image/png',
  });

  assert.match(uploadUrl, /\/test-cloud\/image\/upload$/);
  assert.match(uploaded.secureUrl, /\/image\/upload\//);
});
