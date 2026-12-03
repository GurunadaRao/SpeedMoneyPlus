const router = require('express').Router();
const { parseKey } = require('../lib/idempotency');
const { verifyCustomerAuth } = require('../middleware/auth');
const { onboardingStepLimiter } = require('../middleware/rateLimiters');
const orchestrator = require('./onboarding.orchestrator');
const steps = require('./steps');

router.use(verifyCustomerAuth, onboardingStepLimiter);

router.get('/state', async (req, res) => res.json(await orchestrator.getState(req.user.uid)));

for (const name of Object.keys(steps)) {
  router.post(`/${name}`, async (req, res) => res.json(await orchestrator.run(req.user.uid, name, req.body, parseKey(req))));
}

module.exports = router;
