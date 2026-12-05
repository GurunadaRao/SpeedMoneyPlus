// /api/agent — field agents (role claim `agent`, live check against agents/{uid}). Every route needs `agent.collect`.
const router = require('express').Router();
const { verifyAgentAuth } = require('../middleware/auth');
const { agentLimiter } = require('../middleware/rateLimiters');
const { requirePermission } = require('../security/permissions');
const { parseKey } = require('../lib/idempotency');
const { param } = require('./common');
const agent = require('./agent.service');
const field = require('./fieldops.service');
const inbox = require('../lib/inbox');
const pushTokens = require('../lib/pushTokens');

router.use(verifyAgentAuth, agentLimiter, requirePermission('agent.collect'));

router.get('/portfolio', async (req, res) => res.json(await agent.portfolio(req.user.uid)));
router.post('/payments/cash', async (req, res) => res.status(201).json(await agent.recordCash(req.user.uid, req.body, parseKey(req, { required: true }))));
router.get('/loans/:id', async (req, res) => res.json(await agent.loanDetail(req.user.uid, param(req, 'id', 'ln'))));
// Cash, online (a UPI QR on the agent's phone that the customer scans; 'checkout' kept for older app builds) or both;
// optional carry-forward of the rest.
router.post('/collections', async (req, res) => res.status(201).json(await agent.collect(req.user.uid, req.body, parseKey(req, { required: true }))));
router.get('/collections/:collectionId', async (req, res) => res.json(await agent.getCollection(req.user.uid, agent.collectionIdParam(req.params.collectionId))));
// Withdraw the online part of a collection the customer will not pay (closes its QR); the cash part stays recorded.
router.post('/collections/:collectionId/cancel', async (req, res) => res.json(await agent.cancelCollection(req.user.uid, agent.collectionIdParam(req.params.collectionId))));
router.post('/handovers', async (req, res) => res.status(201).json(await agent.submitHandover(req.user.uid, req.body)));
router.get('/handovers', async (req, res) => res.json(await agent.listHandovers({ agentId: req.user.uid })));
// field operations: visits, promises, follow-ups, contact history, performance, conduct
router.post('/visits', async (req, res) => res.status(201).json(await field.logVisit(req.user.uid, req.body, parseKey(req, { required: true }))));
router.get('/follow-ups', async (req, res) => res.json(await field.followUps(req.user.uid, req.query)));
router.get('/loans/:id/history', async (req, res) => res.json(await field.history(param(req, 'id', 'ln'), { agentUid: req.user.uid })));
router.get('/performance', async (req, res) => res.json(await field.performance(req.user.uid, req.query.month)));
router.get('/conduct', async (req, res) => res.json(await field.conduct(req.user.uid)));
router.post('/conduct/ack', async (req, res) => res.json(await field.acknowledgeConduct(req.user.uid, req.body)));
router.get('/notifications', async (req, res) => res.json(await inbox.list(`agents/${req.user.uid}`)));
router.post('/notifications/read', async (req, res) => res.json(await inbox.markRead(`agents/${req.user.uid}`, req.body)));
router.post('/push-token', async (req, res) => res.json(await pushTokens.register('agent', req.user.uid, req.body)));
router.delete('/push-token', async (req, res) => res.json(await pushTokens.unregister('agent', req.user.uid, req.body)));

module.exports = router;
