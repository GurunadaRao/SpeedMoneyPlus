const router = require('express').Router();
const { verifyCustomerAuth } = require('../middleware/auth');
const { writableAccount } = require('../middleware/accountGuard');
const { profileLimiter } = require('../middleware/rateLimiters');
const profile = require('./profile.service');
const requests = require('./edit-requests/editRequest.service');

router.use(verifyCustomerAuth, profileLimiter, writableAccount());

router.get('/', async (req, res) => res.json(await profile.getProfile(req.user.uid)));
router.patch('/', async (req, res) => res.json(await profile.patchProfile(req.user.uid, req.body)));

router.post('/edit-requests', async (req, res) => res.status(201).json(await requests.create(req.user.uid, req.body)));
router.get('/edit-requests', async (req, res) => res.json(await requests.listOwn(req.user.uid)));
router.post('/edit-requests/:id/cancel', async (req, res) => res.json(await requests.cancel(req.user.uid, req.params.id)));

module.exports = router;
