// /api/documents: the customer's generated documents (agreement, disbursement letter, EMI invoices, No Objection Certificate).
// Downloads are short-lived signed links; reading stays open to suspended accounts.
const router = require('express').Router();
const { z } = require('zod');
const { verifyCustomerAuth } = require('../middleware/auth');
const { loanLimiter } = require('../middleware/rateLimiters');
const { ID } = require('../loans/common');
const documents = require('./document.service');

const listQuery = z.object({ loanId: z.string().regex(ID('ln')) }).strict();

router.use(verifyCustomerAuth, loanLimiter);
router.get('/', async (req, res) => res.json(await documents.listOwn(req.user.uid, listQuery.parse(req.query).loanId)));
router.get('/:docId/download', async (req, res) => res.json(await documents.downloadOwn(req.user.uid, documents.docIdParam(req.params.docId))));

module.exports = router;
