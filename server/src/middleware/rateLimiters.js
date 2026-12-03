const rateLimit = require('express-rate-limit');
const config = require('../config');

const make = (windowMin, limit) =>
  rateLimit({
    windowMs: windowMin * 60 * 1000,
    limit,
    // Tests and local manual testing (DEV_RELAX_LIMITS, never on in production) share one IP — via adb reverse
    // every phone request looks like 127.0.0.1 — so the per-IP limits would lock the tester out.
    skip: () => process.env.NODE_ENV === 'test' || config.devRelaxLimits,
    standardHeaders: 'draft-7',
    legacyHeaders: false,
    message: { error: { code: 'RATE_LIMITED' } },
  });

module.exports = {
  otpVerifyLimiter: make(15, 40), // per IP only; many phones share one IP on carrier NAT. Per-number caps are the real guard
  otpStartLimiter: make(15, 20),
  onboardingStepLimiter: make(15, 60),
  profileLimiter: make(15, 30),
  adminLoginLimiter: make(15, 10), // per IP; the per-account lockout is separate
  adminLimiter: make(15, 60), // report §6.1: 60 req / 15m
  loanLimiter: make(15, 120), // customer loan endpoints
  agentLimiter: make(15, 120),
  verifyLimiter: make(15, 60), // public document verification (per IP)
  uploadLimiter: make(15, 60), // KYC upload relay (per IP; each upload also needs a signed, expiring link)
  webhookLimiter: make(1, 300), // payment gateway callbacks (signature-checked as well)
};
