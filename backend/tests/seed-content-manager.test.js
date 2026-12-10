const test = require('node:test');
const assert = require('node:assert/strict');
const {
  normalizePhone,
  localDatabaseHost,
  validatePassword,
} = require('../scripts/seed-content-manager');

test('normalizes Ethiopian mobile phone numbers without changing other formats', () => {
  assert.equal(normalizePhone('0974268517'), '+251974268517');
  assert.equal(normalizePhone('974268517'), '+251974268517');
  assert.equal(normalizePhone('+251974268517'), '+251974268517');
  assert.equal(normalizePhone('12345'), '12345');
});

test('detects local database hosts and rejects invalid connection URLs', () => {
  assert.equal(localDatabaseHost('postgresql://user:pass@localhost:5432/db'), 'localhost');
  assert.equal(localDatabaseHost('postgresql://user:pass@127.0.0.1:5432/db'), '127.0.0.1');
  assert.equal(localDatabaseHost('postgresql://user:pass@db.example.com:5432/db'), 'db.example.com');
  assert.throws(() => localDatabaseHost('not-a-database-url'), /missing or invalid/);
});

test('requires a new password long enough for an account with upload access', () => {
  assert.throws(() => validatePassword('short'), /at least 12 characters/);
  assert.throws(() => validatePassword('a'.repeat(73)), /at most 72 UTF-8 bytes/);
  assert.doesNotThrow(() => validatePassword('a-new-strong-password'));
});
