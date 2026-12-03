// POST /api/messaging/receipts — delivery receipts from the SMS / email / WhatsApp / voice vendor.
// Mounted in app.js BEFORE the JSON parser with express.raw: the vendor signs the exact bytes it sent (HMAC-SHA256 hex in
// X-Signature, keyed by MESSAGING_WEBHOOK_SECRET). Without the secret the endpoint does not exist (404).
const crypto = require('node:crypto');
const router = require('express').Router();
const config = require('../config');
const { AppError } = require('../errors');
const messaging = require('./messaging.service');

router.post('/', async (req, res) => {
  const secret = config.messagingWebhookSecret;
  if (!secret) throw new AppError(404, 'NOT_FOUND');
  const given = req.get('x-signature');
  const want = crypto.createHmac('sha256', secret).update(Buffer.isBuffer(req.body) ? req.body : '').digest('hex');
  if (typeof given !== 'string' || given.length !== want.length || !crypto.timingSafeEqual(Buffer.from(given), Buffer.from(want))) throw new AppError(401, 'INVALID_SIGNATURE');
  let body;
  try { body = JSON.parse(req.body.toString('utf8')); } catch { throw new AppError(400, 'INVALID_PAYLOAD'); }
  res.json(await messaging.applyReceipts(body));
});

module.exports = router;
