const router = require('express').Router();
const c = require('./auth.controller');
const { otpStartLimiter, otpVerifyLimiter } = require('../middleware/rateLimiters');

// Customer sign-in itself is Firebase email + password on the device (no server hop). These routes cover the two
// paths that need a verified phone: register (phone OTP → email OTP → password) and forgot password (phone OTP → new password).
router.post('/phone/start', otpStartLimiter, c.phoneStart);
router.post('/phone/resend', otpStartLimiter, c.phoneResend);
router.post('/phone/verify', otpVerifyLimiter, c.phoneVerify);
router.post('/email/start', otpStartLimiter, c.emailStart);
router.post('/email/resend', otpStartLimiter, c.emailResend);
router.post('/email/verify', otpVerifyLimiter, c.emailVerify);
router.post('/register', otpVerifyLimiter, c.register);
router.post('/password/reset', otpVerifyLimiter, c.resetPassword);
router.post('/login/otp', otpVerifyLimiter, c.signInWithResetProof); // forgot password → "Skip & sign in"

module.exports = router;
