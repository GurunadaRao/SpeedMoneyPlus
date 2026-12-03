const router = require('express').Router();
const { z } = require('zod');
const { email } = require('../../lib/validators');
const { MAX_LENGTH } = require('../../lib/passwordHasher');
const { verifyAdminAuth } = require('../../middleware/auth');
const { adminLoginLimiter, adminLimiter } = require('../../middleware/rateLimiters');
const service = require('./adminAuth.module');
const pushTokens = require('../../lib/pushTokens');
const twoFactor = require('./twofactor.service');

const loginBody = z.object({ email, password: z.string().min(1).max(MAX_LENGTH) }).strict();

router.post('/login', adminLoginLimiter, async (req, res) => {
  const { email, password } = loginBody.parse(req.body);
  res.json(await service.login({ email, password, ip: req.ip }));
});

// Two-factor: the second login step is public (it holds a short-lived challenge); managing it needs a signed-in admin.
router.post('/2fa/verify', adminLoginLimiter, async (req, res) => res.json(await service.completeLogin(req.body, { ip: req.ip })));
router.get('/2fa', verifyAdminAuth, adminLimiter, async (req, res) => res.json(await twoFactor.status(req.admin.adminId)));
router.post('/2fa/setup', verifyAdminAuth, adminLimiter, async (req, res) => res.status(201).json(await twoFactor.setup(req.admin.adminId, req.admin.email)));
router.post('/2fa/enable', verifyAdminAuth, adminLimiter, async (req, res) => res.json(await twoFactor.enable(req.admin.adminId, req.body)));
router.post('/2fa/disable', verifyAdminAuth, adminLimiter, async (req, res) => res.json(await twoFactor.disable(req.admin.adminId, req.body)));

router.get('/me', verifyAdminAuth, adminLimiter, (req, res) => res.json({ admin: service.publicAdmin(req.admin) }));

router.post('/logout', verifyAdminAuth, adminLimiter, async (req, res) => {
  await service.logout(req.admin.adminId);
  await pushTokens.removeAll('admin', req.admin.adminId); // a signed-out device must not keep receiving pushes
  res.status(204).end();
});

module.exports = router;
