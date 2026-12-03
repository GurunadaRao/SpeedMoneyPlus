// POST /api/mandates/callback: results from the auto-debit (NACH / UPI AutoPay) vendor.
// Mounted in app.js BEFORE the JSON parser with express.raw: the vendor signs the exact bytes it sent (HMAC-SHA256 hex in
// X-Signature, keyed by MANDATE_WEBHOOK_SECRET). Without the secret the endpoint does not exist (404).
const crypto = require('node:crypto');
const router = require('express').Router();
const config = require('../config');
const { AppError } = require('../errors');
const mandates = require('./mandate.service');

router.post('/', async (req, res) => {
  const secret = config.mandateWebhookSecret;
  if (!secret) throw new AppError(404, 'NOT_FOUND');
  const given = req.get('x-signature');
  const want = crypto.createHmac('sha256', secret).update(Buffer.isBuffer(req.body) ? req.body : '').digest('hex');
  if (typeof given !== 'string' || given.length !== want.length || !crypto.timingSafeEqual(Buffer.from(given), Buffer.from(want))) throw new AppError(401, 'INVALID_SIGNATURE');
  if (!Buffer.isBuffer(req.body)) throw new AppError(400, 'INVALID_PAYLOAD');
  res.json(await mandates.handleCallback(req.body));
});

module.exports = router;
