// Customer loan endpoints (/api/loans). Every query is scoped by the uid in the verified token, never by a uid in the request.
const router = require('express').Router();
const { verifyCustomerAuth } = require('../middleware/auth');
const { writableAccount } = require('../middleware/accountGuard');
const { loanLimiter, otpStartLimiter, otpVerifyLimiter } = require('../middleware/rateLimiters');
const { parseKey } = require('../lib/idempotency');
const { param, LOAN_ID } = require('./common');
const products = require('./products.service');
const application = require('./application.service');
const statements = require('./statement.service');
const kyc = require('./kyc.service');
const review = require('./review.service');
const bank = require('./bank.service');
const agreement = require('./agreement.service');
const payments = require('./payments.service');
const adjustments = require('./adjustments.service');
const lifecycle = require('./lifecycle.service');
const mandates = require('./mandate.service');
const disbursement = require('./disbursement.service');

// A suspended customer may still read and pay (open a payment order, or cancel their own open one); quoting is a read.
router.use(verifyCustomerAuth, loanLimiter, writableAccount({ allow: [/^\/quote$/, new RegExp(`^/${LOAN_ID}/payments/order$`), new RegExp(`^/${LOAN_ID}/payments/orders/ord_[a-f0-9]{24}/cancel$`)] }));

router.get('/products', async (_req, res) => res.json(await products.customerList()));
router.post('/quote', async (req, res) => res.json(await application.quote(req.body)));

router.post('/', async (req, res) => res.status(201).json(await application.apply(req.user.uid, req.body, parseKey(req, { required: true }))));
router.get('/', async (req, res) => res.json(await application.listOwn(req.user.uid)));
router.get('/:loanId', async (req, res) => res.json(await application.getOwn(req.user.uid, param(req, 'loanId', 'ln'))));
router.get('/:loanId/timeline', async (req, res) => res.json(await application.timelineOwn(req.user.uid, param(req, 'loanId', 'ln'))));
router.post('/:loanId/cancel', async (req, res) => res.json(await application.cancel(req.user.uid, param(req, 'loanId', 'ln'))));
router.post('/:loanId/uploads/sign', async (req, res) => res.status(201).json(await kyc.signUpload(req.user.uid, param(req, 'loanId', 'ln'), req.body)));
router.get('/:loanId/disbursement/proof', async (req, res) => res.json(await disbursement.proofLink(param(req, 'loanId', 'ln'), { uid: req.user.uid })));
router.get('/:loanId/schedule',async (req, res) => res.json(await payments.scheduleOwn(req.user.uid, param(req, 'loanId', 'ln'))));
router.get('/:loanId/statement', async (req, res) => statements.respondOwn(res, req.user.uid, param(req, 'loanId', 'ln'), req.query.format));
router.get('/:loanId/payments', async (req, res) => res.json(await payments.paymentsOwn(req.user.uid, param(req, 'loanId', 'ln'))));
router.post('/:loanId/payments/order', async (req, res) => res.status(201).json(await payments.createOrder(req.user.uid, param(req, 'loanId', 'ln'), req.body)));
// The Pay sheet: where an order stands (asks the gateway; safe to poll), and cancelling an open one (closes its QR).
router.get('/:loanId/payments/orders/:orderId', async (req, res) => res.json(await payments.orderStatusOwn(req.user.uid, param(req, 'loanId', 'ln'), param(req, 'orderId', 'ord'))));
router.post('/:loanId/payments/orders/:orderId/cancel', async (req, res) => res.json(await payments.cancelOrderOwn(req.user.uid, param(req, 'loanId', 'ln'), param(req, 'orderId', 'ord'))));
router.get('/:loanId/foreclosure', async (req, res) => res.json(await adjustments.foreclosureQuoteOwn(req.user.uid, param(req, 'loanId', 'ln'))));
router.post('/:loanId/foreclosure/order', async (req, res) => res.status(201).json(await adjustments.foreclosureOrderOwn(req.user.uid, param(req, 'loanId', 'ln'))));
router.get('/:loanId/mandate', async (req, res) => res.json(await mandates.ownMandate(req.user.uid, param(req, 'loanId', 'ln'))));
router.post('/:loanId/mandate', async (req, res) => res.status(201).json(await mandates.register(req.user.uid, param(req, 'loanId', 'ln'), req.body)));
router.post('/:loanId/mandate/cancel', async (req, res) => res.json(await mandates.cancelOwn(req.user.uid, param(req, 'loanId', 'ln'))));
router.get('/:loanId/cooling-off', async (req, res) => res.json(await lifecycle.coolingOffQuoteOwn(req.user.uid, param(req, 'loanId', 'ln'))));
router.post('/:loanId/cooling-off/order', async (req, res) => res.status(201).json(await lifecycle.coolingOffOrderOwn(req.user.uid, param(req, 'loanId', 'ln'))));
router.get('/:loanId/top-up', async (req, res) => res.json(await lifecycle.topUpOwn(req.user.uid, param(req, 'loanId', 'ln'))));
router.post('/:loanId/top-up', async (req, res) => res.status(201).json(await lifecycle.requestTopUp(req.user.uid, param(req, 'loanId', 'ln'), req.body)));
router.post('/:loanId/payments/verify', async (req, res) => res.json(await payments.verifyPayment(req.user.uid, param(req, 'loanId', 'ln'), req.body)));
router.post('/:loanId/bank',async (req, res) => res.json(await bank.submitBank(req.user.uid, param(req, 'loanId', 'ln'), req.body, parseKey(req))));
router.get('/:loanId/kfs', async (req, res) => res.json(await agreement.getKfs(req.user.uid, param(req, 'loanId', 'ln'))));
router.post('/:loanId/emi-start', async (req, res) => res.json(await agreement.chooseEmiStart(req.user.uid, param(req, 'loanId', 'ln'), req.body)));
router.post('/:loanId/esign/start', otpStartLimiter, async (req, res) => res.status(201).json(await agreement.startEsign(req.user.uid, param(req, 'loanId', 'ln'), req.body)));
router.post('/:loanId/esign/verify', otpVerifyLimiter, async (req, res) => res.json(await agreement.verifyEsign(req.user.uid, param(req, 'loanId', 'ln'), req.body, { ip: req.ip, userAgent: req.get('user-agent') })));
router.post('/:loanId/resubmit',async (req, res) => res.json(await review.resubmit(req.user.uid, param(req, 'loanId', 'ln'), req.body, parseKey(req))));
router.post('/:loanId/kyc',async (req, res) => res.json(await kyc.submitKyc(req.user.uid, param(req, 'loanId', 'ln'), req.body, parseKey(req))));

module.exports = router;
