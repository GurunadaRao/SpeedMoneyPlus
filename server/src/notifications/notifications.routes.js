// /api/notifications: the customer's in-app inbox, and the device token used for push (Phase 3 M9).
const router = require('express').Router();
const { verifyCustomerAuth } = require('../middleware/auth');
const { loanLimiter } = require('../middleware/rateLimiters');
const inbox = require('../lib/inbox');
const pushTokens = require('../lib/pushTokens');

router.use(verifyCustomerAuth, loanLimiter); // a suspended customer still receives notices (that is how they learn of it)

router.get('/', async (req, res) => res.json(await inbox.list(`users/${req.user.uid}`)));
router.post('/read', async (req, res) => res.json(await inbox.markRead(`users/${req.user.uid}`, req.body)));
router.post('/push-token', async (req, res) => res.json(await pushTokens.register('customer', req.user.uid, req.body)));
router.delete('/push-token', async (req, res) => res.json(await pushTokens.unregister('customer', req.user.uid, req.body)));

module.exports = router;
