// /api/me: a customer's own compliance and support endpoints (grievances, consent, data requests, preferences).
// Everything is scoped by the uid in the verified token. A suspended customer keeps access, because these are their rights.
const router = require('express').Router();
const { verifyCustomerAuth } = require('../middleware/auth');
const { loanLimiter } = require('../middleware/rateLimiters');
const { parseKey } = require('../lib/idempotency');
const c = require('./compliance.service');
const messaging = require('../messaging/messaging.service');
const faq = require('../content/faq.service');
const rewards = require('../loans/rewards.service');

router.use(verifyCustomerAuth, loanLimiter);

const ctx = (req) => ({ ip: req.ip, userAgent: req.get('user-agent') });

router.post('/grievances', async (req, res) => res.status(201).json(await c.fileGrievance(req.user.uid, req.body, parseKey(req))));
router.get('/grievances', async (req, res) => res.json(await c.listOwnGrievances(req.user.uid)));
router.get('/grievances/:id', async (req, res) => res.json(await c.ownGrievance(req.user.uid, req.params.id)));
router.post('/grievances/:id/messages', async (req, res) => res.status(201).json(await c.customerReply(req.user.uid, req.params.id, req.body)));
router.post('/grievances/:id/rating', async (req, res) => res.json(await c.rate(req.user.uid, req.params.id, req.body)));

router.get('/consents', async (req, res) => res.json(await c.listConsents(req.user.uid)));
router.put('/consents/:purpose', async (req, res) => res.json(await c.setConsent(req.user.uid, req.params.purpose, req.body, ctx(req))));

router.post('/data-requests', async (req, res) => res.status(201).json(await c.requestData(req.user.uid, req.body)));
router.get('/data-requests', async (req, res) => res.json(await c.listOwnRequests(req.user.uid)));
router.get('/data-export', async (req, res) => res.json(await c.exportMine(req.user.uid)));

router.get('/faq', async (req, res) => res.json(await faq.listOwn(req.user.uid, req.query)));
router.get('/rewards', async (req, res) => res.json(await rewards.listOwn(req.user.uid)));
router.get('/dnd', async (req, res) => res.json(await messaging.getDnd(req.user.uid)));
router.put('/dnd', async (req, res) => res.json(await messaging.setDnd(req.user.uid, req.body)));

router.get('/preferences', async (req, res) => res.json(await c.getPrefs(req.user.uid)));
router.put('/preferences', async (req, res) => res.json(await c.setPrefs(req.user.uid, req.body, ctx(req))));

module.exports = router;
