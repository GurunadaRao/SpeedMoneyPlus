// Public: the Terms and Conditions text. One versioned file (terms.v1.json) is the single source for the customer
// app and, later, the sanction letter annexure. No personal data, so no sign-in.
const router = require('express').Router();
const { verifyLimiter } = require('../middleware/rateLimiters');
const terms = require('./terms.v1.json');

router.use(verifyLimiter);
router.get('/', (_req, res) => {
  res.set('Cache-Control', 'public, max-age=300');
  res.json(terms);
});

module.exports = router;
