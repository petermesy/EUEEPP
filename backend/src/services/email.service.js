const nodemailer = require('nodemailer');
const { HttpError } = require('../errors/http-error');

function createEmailService(config, transport) {
  const mailTransport = transport || (
    config.smtp.host && config.smtp.user && config.smtp.password
      ? nodemailer.createTransport({
        host: config.smtp.host,
        port: config.smtp.port,
        secure: config.smtp.secure,
        auth: {
          user: config.smtp.user,
          pass: config.smtp.password,
        },
      })
      : null
  );

  async function sendOtp({ to, code, purpose, expiresInMinutes }) {
    if (!mailTransport || !config.smtp.from) {
      throw new HttpError(503, 'Email delivery is temporarily unavailable.');
    }

    const isReset = purpose === 'PASSWORD_RESET';
    try {
      await mailTransport.sendMail({
        from: config.smtp.from,
        to,
        subject: isReset ? 'Password reset code' : 'Verify your EUEE Prep account',
        text: `Your ${isReset ? 'password reset' : 'email verification'} code is ${code}. It expires in ${expiresInMinutes} minutes. Do not share this code with anyone.`,
      });
    } catch (error) {
      process.stderr.write(`${JSON.stringify({
        level: 'error',
        message: 'SMTP provider rejected an OTP delivery request',
        error: error?.name || 'Error',
      })}\n`);
      throw new HttpError(503, 'Email delivery is temporarily unavailable.');
    }
  }

  return { sendOtp };
}

module.exports = { createEmailService };
