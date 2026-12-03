// /api/agent/auth: password sign-in for field agents. Same rules as admin sign-in (lib/staffAccounts + adminAuth.service):
// generic errors, constant-time unknown email, lockout after repeated failures, logout revokes every session.
const router = require('express').Router();
const { z } = require('zod');
const { auth } = require('../config/firebase');
const config = require('../config');
const { email } = require('../lib/validators');
const hasher = require('../lib/passwordHasher');
const { verifyAgentAuth } = require('../middleware/auth');
const { adminLoginLimiter, agentLimiter } = require('../middleware/rateLimiters');
const { createAdminAuthService } = require('../admin/auth/adminAuth.service');
const repo = require('./agent.repository');
const pushTokens = require('../lib/pushTokens');

const publicAgent = (a) => ({ agentId: a.agentId, email: a.email ?? null, name: a.name, phone: a.phone ?? null });
const service = createAdminAuthService({
  repo, hasher, policy: config.policy,
  tokens: { mint: (agentId) => auth().createCustomToken(agentId, { role: 'agent' }), revokeAll: (agentId) => auth().revokeRefreshTokens(agentId) },
  account: { key: 'agent', id: (a) => a.agentId, view: publicAgent },
});

const loginBody = z.object({ email, password: z.string().min(1).max(hasher.MAX_LENGTH) }).strict();

router.post('/login', adminLoginLimiter, async (req, res) => {
  const { email: e, password } = loginBody.parse(req.body);
  res.json(await service.login({ email: e, password, ip: req.ip }));
});

router.get('/me', verifyAgentAuth, agentLimiter, async (req, res) => res.json({ agent: publicAgent(await repo.getAgent(req.user.uid)) }));

router.post('/logout', verifyAgentAuth, agentLimiter, async (req, res) => {
  await service.logout(req.user.uid);
  await pushTokens.removeAll('agent', req.user.uid);
  res.status(204).end();
});

module.exports = router;
