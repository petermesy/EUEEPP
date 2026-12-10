#!/usr/bin/env node
require('dotenv').config();

const bcrypt = require('bcryptjs');
const readline = require('node:readline/promises');
const { stdin, stdout } = require('node:process');

const ETHIOPIAN_PHONE = /^\+2519\d{8}$/;
const MIN_PASSWORD_LENGTH = 12;
const MAX_PASSWORD_BYTES = 72;

function normalizePhone(value) {
  const phone = value.trim().replace(/[\s()-]/g, '');
  if (/^09\d{8}$/.test(phone)) return `+251${phone.slice(1)}`;
  if (/^9\d{8}$/.test(phone)) return `+251${phone}`;
  return phone;
}

function localDatabaseHost(databaseUrl) {
  try {
    return new URL(databaseUrl).hostname.toLowerCase();
  } catch {
    throw new Error('DATABASE_URL is missing or invalid.');
  }
}

function validatePassword(password) {
  const byteLength = Buffer.byteLength(password, 'utf8');
  if (password.length < MIN_PASSWORD_LENGTH) {
    throw new Error(`Use a new password with at least ${MIN_PASSWORD_LENGTH} characters.`);
  }
  if (byteLength > MAX_PASSWORD_BYTES) {
    throw new Error(`Password must be at most ${MAX_PASSWORD_BYTES} UTF-8 bytes.`);
  }
}

async function promptHidden(question) {
  if (!stdin.isTTY || typeof stdin.setRawMode !== 'function') {
    throw new Error('Run this command from an interactive terminal to enter the password safely.');
  }

  stdout.write(question);
  stdin.setRawMode(true);
  stdin.resume();
  stdin.setEncoding('utf8');

  return new Promise((resolve, reject) => {
    let value = '';
    const cleanup = () => {
      stdin.removeListener('data', onData);
      stdin.setRawMode(false);
    };
    const onData = (key) => {
      if (key === '\u0003') {
        cleanup();
        stdout.write('\n');
        reject(new Error('Seeding cancelled.'));
        return;
      }
      if (key === '\r' || key === '\n') {
        cleanup();
        stdout.write('\n');
        resolve(value);
        return;
      }
      if (key === '\u007f' || key === '\b') {
        value = value.slice(0, -1);
        return;
      }
      if (key >= ' ' && key !== '\u007f') value += key;
    };
    stdin.on('data', onData);
  });
}

async function seedContentManager() {
  if (process.env.NODE_ENV === 'production') {
    throw new Error('This bootstrap command is disabled when NODE_ENV=production.');
  }
  const host = localDatabaseHost(process.env.DATABASE_URL);
  const localHosts = new Set(['localhost', '127.0.0.1', '::1', '[::1]']);
  if (!localHosts.has(host) && process.env.ALLOW_REMOTE_DEV_DATABASE !== 'true') {
    throw new Error(
      'DATABASE_URL is not a local database. Use a local development database; remote databases are refused by default.',
    );
  }
  if (!stdin.isTTY) {
    throw new Error('Run this command from a local interactive terminal.');
  }

  const terminal = readline.createInterface({ input: stdin, output: stdout });
  let prisma;
  try {
    stdout.write('Local EUEE Prep content-manager bootstrap\n');
    stdout.write(`Database host: ${host}\n`);
    const confirmation = await terminal.question(
      'Type SEED LOCAL CONTENT MANAGER to continue: ',
    );
    if (confirmation !== 'SEED LOCAL CONTENT MANAGER') {
      throw new Error('Confirmation did not match; no account was changed.');
    }

    const phone = normalizePhone(await terminal.question('Phone number: '));
    if (!ETHIOPIAN_PHONE.test(phone)) {
      throw new Error('Phone number must be an Ethiopian mobile number.');
    }
    const name = (await terminal.question('Account display name: ')).trim();
    if (name.length < 2 || name.length > 160) {
      throw new Error('Display name must be between 2 and 160 characters.');
    }
    const email = (await terminal.question('Account email: ')).trim().toLowerCase();
    if (
      email.length > 254 ||
      !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)
    ) {
      throw new Error('Enter a valid email address.');
    }

    terminal.close();
    const password = await promptHidden('New password (input hidden): ');
    validatePassword(password);
    const passwordHash = await bcrypt.hash(password, 12);

    const { PrismaClient } = require('@prisma/client');
    prisma = new PrismaClient();
    await prisma.$connect();

    const existing = await prisma.user.findUnique({ where: { phone } });
    if (!existing) {
      const emailOwner = await prisma.user.findUnique({ where: { email } });
      if (emailOwner) {
        throw new Error('That email is already used by a different account.');
      }
    }

    const user = existing
      ? await prisma.user.update({
        where: { id: existing.id },
        data: {
          passwordHash,
          role: 'CONTENT_MANAGER',
          status: 'ACTIVE',
        },
        select: { id: true, phone: true, role: true, status: true },
      })
      : await prisma.user.create({
        data: {
          name,
          phone,
          email,
          address: 'EUEE Prep content team',
          school: 'EUEE Prep',
          passwordHash,
          role: 'CONTENT_MANAGER',
          status: 'ACTIVE',
        },
        select: { id: true, phone: true, role: true, status: true },
      });

    stdout.write(
      `${existing ? 'Updated existing account' : 'Created account'}: ` +
      `${user.phone} (${user.role}, ${user.status})\n`,
    );
    stdout.write('The password was stored as a hash and was not displayed.\n');
  } finally {
    if (!terminal.closed) terminal.close();
    if (prisma) await prisma.$disconnect();
  }
}

if (require.main === module) {
  seedContentManager().catch((error) => {
    process.stderr.write(`Content-manager seed failed: ${error.message}\n`);
    process.exitCode = 1;
  });
}

module.exports = {
  normalizePhone,
  localDatabaseHost,
  validatePassword,
};
