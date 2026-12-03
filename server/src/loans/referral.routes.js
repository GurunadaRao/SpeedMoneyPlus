// /api/referrals — OTP-verify a referrer's phone before the loan application is submitted.
const router = require('express').Router();
const { verifyCustomerAuth } = require('../middleware/auth');
const { writableAccount } = require('../middleware/accountGuard');
const { otpStartLimiter, otpVerifyLimiter } = require('../middleware/rateLimiters');
const referrals = require('./referral.service');

router.use(verifyCustomerAuth, writableAccount());
router.post('/start', otpStartLimiter, async (req, res) => res.status(201).json(await referrals.start(req.user.uid, req.body)));
router.post('/resend', otpStartLimiter, async (req, res) => res.json(await referrals.resend(req.user.uid, req.body)));
router.post('/verify', otpVerifyLimiter, async (req, res) => res.json(await referrals.verify(req.user.uid, req.body)));

module.exports = router;
