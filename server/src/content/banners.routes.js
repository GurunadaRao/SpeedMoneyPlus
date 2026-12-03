// Public banner endpoints for the customer app's home carousel. No sign-in: banners are marketing content with no
// personal data, and the picture URL must load in a plain <img>/Image.network without an Authorization header.
const router = require('express').Router();
const banners = require('./banners.service');
const { verifyLimiter } = require('../middleware/rateLimiters');

router.use(verifyLimiter);
router.get('/', async (_req, res) => {
  res.set('Cache-Control', 'public, max-age=60'); // a newly published banner shows within a minute
  res.json(await banners.liveList());
});
// The URL carries ?v=<version>, so a cached copy is never stale: a new upload gets a new URL.
router.get('/:id/image', async (req, res) => {
  const { mime, data } = await banners.image(req.params.id);
  res.set({ 'Content-Type': mime, 'Cache-Control': 'public, max-age=31536000, immutable', 'Cross-Origin-Resource-Policy': 'cross-origin' });
  res.send(data);
});

module.exports = router;
