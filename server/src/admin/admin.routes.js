const router = require('express').Router();
const { verifyAdminAuth } = require('../middleware/auth');
const { adminLimiter } = require('../middleware/rateLimiters');
const { requirePermission } = require('../security/permissions');
const requests = require('../profile/edit-requests/editRequest.service');

router.use('/auth', require('./auth/adminAuth.routes')); // /login is public; the other routes verify themselves

router.use(verifyAdminAuth, adminLimiter);
router.use(require('../loans/admin.routes'));
router.use(require('./ops.routes'));
router.use('/profile-edit-requests', requirePermission('profile_edits.review'));

router.get('/profile-edit-requests', async (req, res) => res.json(await requests.adminList(req.query)));
router.post('/profile-edit-requests/:id/approve', async (req, res) => res.json(await requests.approve(req.user.uid, req.params.id, req.body)));
router.post('/profile-edit-requests/:id/reject', async (req, res) => res.json(await requests.reject(req.user.uid, req.params.id, req.body)));

module.exports = router;
