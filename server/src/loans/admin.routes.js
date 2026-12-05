// Admin loan endpoints, mounted under /api/admin (verifyAdminAuth + adminLimiter already applied there).
// Every route names the permission it needs (security/permissions.js); there is no route without one.
const router = require('express').Router();
const { requirePermission: need, can } = require('../security/permissions');
const { parseKey } = require('../lib/idempotency');
const { param } = require('./common');
const products = require('./products.service');
const charges = require('./charges.service');
const adminLoans = require('./adminLoans.service');
const review = require('./review.service');
const bank = require('./bank.service');
const disbursement = require('./disbursement.service');
const payments = require('./payments.service');
const agents = require('./agent.service');
const assignment = require('./assignment.service');
const agentOverview = require('./agentOverview.service');
const staff = require('../admin/staff.service');
const overview = require('./overview.service');
const { AppError } = require('../errors');
const adminUsers = require('../admin/adminUsers.service');
const pushTokens = require('../lib/pushTokens');
const documents = require('../documents/document.service');

router.get('/overview', need('loans.read'), async (_req, res) => res.json(await overview.overview()));
router.get('/notifications', need('loans.read'), async (_req, res) => res.json(await overview.notifications()));
router.post('/notifications/read', need('loans.read'), async (req, res) => res.json(await overview.markRead(req.body)));
router.post('/push-token', need('loans.read'), async (req, res) => res.json(await pushTokens.register('admin', req.user.uid, req.body)));
router.delete('/push-token', need('loans.read'), async (req, res) => res.json(await pushTokens.unregister('admin', req.user.uid, req.body)));

router.get('/loan-charges',need('products.read'), async (_req, res) => res.json(await charges.list()));
router.put('/loan-charges/:code', need('charges.write'), async (req, res) => res.json(await charges.upsert(req.params.code, req.body, req.user.uid)));

router.get('/loan-products', need('products.read'), async (_req, res) => res.json(await products.adminList()));
router.post('/loan-products', need('products.write'), async (req, res) => res.status(201).json(await products.create(req.body, req.user.uid, parseKey(req, { required: true }))));
router.get('/loan-products/:id', need('products.read'), async (req, res) => res.json(await products.adminGet(param(req, 'id', 'lp'))));
router.put('/loan-products/:id', need('products.write'), async (req, res) => res.json(await products.replace(param(req, 'id', 'lp'), req.body, req.user.uid)));

router.get('/loans', need('loans.read'), async (req, res) => res.json(await adminLoans.list(req.query)));
router.get('/loans/:id', need('loans.read'), async (req, res) => res.json(await adminLoans.get(param(req, 'id', 'ln'), { fullApplicant: can(req.user, 'pii.read') })));
router.post('/loans/:id/return', need('loans.review'), async (req, res) => res.json(await review.returnFields(req.user.uid, param(req, 'id', 'ln'), req.body)));
router.post('/loans/:id/clear-return', need('loans.review'), async (req, res) => res.json(await review.clearReturns(req.user.uid, param(req, 'id', 'ln'), req.body)));
router.post('/loans/:id/approve', need('loans.decide'), async (req, res) => res.json(await review.approve(req.user.uid, param(req, 'id', 'ln'))));
router.post('/loans/:id/reject', need('loans.decide'), async (req, res) => res.json(await review.reject(req.user.uid, param(req, 'id', 'ln'), req.body)));
router.post('/loans/:id/verify-bank', need('bank.verify'), async (req, res) => res.json(await bank.verifyBank(req.user.uid, param(req, 'id', 'ln'))));
router.post('/loans/:id/disbursement/start', need('loans.disburse'), async (req, res) => res.json(await disbursement.start(req.user.uid, param(req, 'id', 'ln'))));
router.post('/loans/:id/disbursement/confirm', need('loans.disburse'), async (req, res) => res.json(await disbursement.confirm(req.user.uid, param(req, 'id', 'ln'), req.body, parseKey(req))));
router.post('/loans/:id/disbursement/proof/sign', need('loans.disburse'), async (req, res) => res.status(201).json(await disbursement.signProof(req.user.uid, param(req, 'id', 'ln'), req.body)));
router.post('/loans/:id/disbursement/proof', need('loans.disburse'), async (req, res) => res.json(await disbursement.attachProof(req.user.uid, param(req, 'id', 'ln'), req.body)));
router.get('/loans/:id/disbursement/proof', need('loans.read'), async (req, res) => res.json(await disbursement.proofLink(param(req, 'id', 'ln'), { adminId: req.user.uid })));
router.get('/loans/:id/payments', need('loans.read'), async (req, res) => res.json(await payments.paymentsAdmin(param(req, 'id', 'ln'))));
router.post('/loans/:id/payments', need('payments.record'), async (req, res) => res.status(201).json(await payments.recordManual(req.user.uid, param(req, 'id', 'ln'), req.body)));
router.post('/payments/:paymentId/reverse', need('payments.reverse'), async (req, res) => res.json(await payments.reverse(req.user.uid, param(req, 'paymentId', 'pay'), req.body)));
router.post('/loans/:id/assign-agent', need('agents.manage'), async (req, res) => res.json(await assignment.assign(req.user.uid, param(req, 'id', 'ln'), req.body)));
router.get('/handovers', need('loans.read'), async (req, res) => res.json(await agents.listHandovers(req.query)));
router.post('/handovers/:handoverId/confirm', need('payments.record'), async (req, res) => res.json(await agents.confirmHandover(req.user.uid, param(req, 'handoverId', 'hov'))));
router.post('/customers/:uid/lending-reset', need('lending.reset'), async (req, res) => {
  if (!/^[A-Za-z0-9_-]{6,128}$/.test(req.params.uid)) throw new AppError(404, 'NOT_FOUND');
  res.json(await review.resetLending(req.user.uid, req.params.uid));
});
// Account and record control (Phase 3 M1): reason + confirmation required, audited.
router.post('/users/:uid/access', need('users.manage'), async (req, res) => res.json(await adminUsers.setAccess(req.user.uid, req.params.uid, req.body)));
router.post('/users/:uid/archive', need('users.manage'), async (req, res) => res.json(await adminUsers.archive(req.user.uid, req.params.uid, req.body)));
router.delete('/loans/:id', need('loans.delete'), async (req, res) => res.json(await adminLoans.remove(req.user.uid, param(req, 'id', 'ln'), req.body)));
// Generated documents (PDFs): list, signed download (audited), retry a failed render.
router.get('/loans/:id/generated-documents', need('loans.read'), async (req, res) => res.json(await documents.listForLoan(param(req, 'id', 'ln'))));
router.get('/generated-documents/:docId/download', need('loans.read'), async (req, res) => res.json(await documents.downloadStaff(req.user.uid, documents.docIdParam(req.params.docId))));
router.post('/generated-documents/:docId/retry', need('payments.record'), async (req, res) => res.json(await documents.retry(req.user.uid, documents.docIdParam(req.params.docId))));
// Full identifiers and document links: separate permission, audited before anything is returned.
router.get('/loans/:id/pii', need('pii.read'), async (req, res) => res.json(await adminLoans.viewPii(req.user.uid, param(req, 'id', 'ln'))));
router.get('/loans/:id/documents/:docId/url', need('pii.read'), async (req, res) => res.json(await adminLoans.documentUrl(req.user.uid, param(req, 'id', 'ln'), param(req, 'docId', 'doc'))));


// Staff accounts (super_admin) and field agents (Phase 3 M2).
router.get('/staff', need('staff.manage'), async (_req, res) => res.json(await staff.listAdmins()));
router.post('/staff', need('staff.manage'), async (req, res) => res.status(201).json(await staff.createAdmin(req.user.uid, req.body)));
router.post('/staff/:id/role', need('staff.manage'), async (req, res) => res.json(await staff.setAdminRole(req.user.uid, req.params.id, req.body)));
router.post('/staff/:id/status', need('staff.manage'), async (req, res) => res.json(await staff.setAdminStatus(req.user.uid, req.params.id, req.body)));
router.post('/staff/:id/password', need('staff.manage'), async (req, res) => res.json(await staff.setAdminPassword(req.user.uid, req.params.id, req.body)));

router.get('/agents', need('loans.read'), async (_req, res) => res.json(await agentOverview.list()));
router.post('/agents', need('agents.manage'), async (req, res) => res.status(201).json(await staff.createAgent(req.user.uid, req.body)));
router.get('/agents/:id', need('loans.read'), async (req, res) => res.json(await agentOverview.overview(req.params.id)));
router.post('/agents/:id/status', need('agents.manage'), async (req, res) => res.json(await staff.setAgentStatus(req.user.uid, req.params.id, req.body)));
router.post('/agents/:id/password', need('agents.manage'), async (req, res) => res.json(await staff.setAgentPassword(req.user.uid, req.params.id, req.body)));
router.get('/agents/:id/collections', need('loans.read'), async (req, res) => res.json(await agentOverview.collections(req.params.id, req.query)));
router.get('/agents/:id/customers', need('loans.read'), async (req, res) => res.json(await agentOverview.customers(req.params.id)));
router.get('/agents/:id/assignments', need('loans.read'), async (req, res) => res.json(await assignment.listForAgent(staff.staffId(req.params.id), req.query)));
router.post('/agents/:id/assignments/:asgId/revoke', need('agents.manage'), async (req, res) =>
  res.json(await assignment.revoke(req.user.uid, staff.staffId(req.params.id), param(req, 'asgId', 'asg'), req.body)));

module.exports = router;
