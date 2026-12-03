// POST /api/payments/webhook — mounted in app.js BEFORE the JSON parser with express.raw, because the gateway's
// signature is computed over the exact bytes it sent. No auth header: the HMAC signature is the authentication.
const router = require('express').Router();
const payments = require('./payments.service');

router.post('/', async (req, res) => res.json(await payments.handleWebhook(req.body, req.headers)));

module.exports = router;
