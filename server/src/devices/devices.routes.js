const router = require('express').Router();
const { z } = require('zod');
const { verifyCustomerAuth } = require('../middleware/auth');
const { onboardingStepLimiter } = require('../middleware/rateLimiters');
const svc = require('./device.service');

const eventSchema = z.enum(['login', 'app_open']);

router.post('/heartbeat', verifyCustomerAuth, onboardingStepLimiter, async (req, res) => {
  const event = eventSchema.default('app_open').parse(req.body?.event);
  res.json(await svc.heartbeat(req.user.uid, { ...req.body, event }));
});

module.exports = router;
