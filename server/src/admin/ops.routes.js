// Phase 4 admin endpoints (insights, audit, operations, and the modules added after them), mounted under /api/admin
// behind verifyAdminAuth. Every route names the permission it needs; the static route test scans this file too.
const router = require('express').Router();
const { requirePermission: need } = require('../security/permissions');
const insights = require('../insights/insights.service');
const analytics = require('../insights/analytics.service');
const ops = require('../ops/ops.service');
const jobs = require('../jobs');
const { param } = require('../loans/common');
const adjustments = require('../loans/adjustments.service');
const refunds = require('../loans/refunds.service');
const lifecycle = require('../loans/lifecycle.service');
const compliance = require('../compliance/compliance.service');
const field = require('../loans/fieldops.service');
const risk = require('../risk/risk.service');
const accounting = require('../accounting/accounting.service');
const twoFactor = require('./auth/twofactor.service');
const messaging = require('../messaging/messaging.service');
const templates = require('../messaging/templates');
const faq = require('../content/faq.service');
const banners = require('../content/banners.service');
const express = require('express');
const reconciliation = require('../accounting/reconciliation.service');
const mandates = require('../loans/mandate.service');
const rewards = require('../loans/rewards.service');
const reports = require('../insights/reports.service');
const notary = require('../notary/notary.service');

// customers & analytics
router.get('/customers', need('loans.read'), async (req, res) => res.json(await insights.customers(req.query)));
router.get('/customers/:uid', need('loans.read'), async (req, res) => res.json(await insights.customer(req.params.uid)));
// Notary documents kept under a customer (admins only; never shown to customers or agents). Upload = sign → PUT → create.
router.get('/customers/:uid/notary', need('notary.manage'), async (req, res) => res.json(await notary.list(req.params.uid)));
router.post('/customers/:uid/notary/sign', need('notary.manage'), async (req, res) => res.status(201).json(await notary.sign(req.params.uid, req.body)));
router.post('/customers/:uid/notary', need('notary.manage'), async (req, res) => res.status(201).json(await notary.create(req.user.uid, req.params.uid, req.body)));
router.get('/notary/:docId/url', need('notary.manage'), async (req, res) => res.json(await notary.link(req.user.uid, req.params.docId)));
router.post('/notary/:docId/remove', need('notary.manage'), async (req, res) => res.json(await notary.remove(req.user.uid, req.params.docId, req.body)));
router.get('/analytics/kpis', need('reports.read'), async (_req, res) => res.json(await insights.kpis()));
router.get('/analytics/collections', need('reports.read'), async (req, res) => res.json(await insights.collectionsSeries(req.query)));
router.get('/analytics/overview', need('reports.read'), async (req, res) => res.json(await analytics.overview(req.query)));

// audit trail (searchable; ?format=csv downloads it)
router.get('/audit', need('audit.read'), async (req, res) => {
  if (req.query.format === 'csv') {
    const { format, ...rest } = req.query;
    res.set({ 'Content-Type': 'text/csv; charset=utf-8', 'Content-Disposition': 'attachment; filename="audit.csv"' });
    return res.send(await insights.auditCsv(rest));
  }
  return res.json(await insights.audit(req.query));
});

// early closure, waivers and write-offs (a second admin approves)
router.get('/loans/:id/foreclosure', need('loans.read'), async (req, res) => res.json(await adjustments.foreclosureQuoteAdmin(param(req, 'id', 'ln'))));
router.post('/loans/:id/foreclose', need('payments.record'), async (req, res) => res.status(201).json(await adjustments.forecloseManual(req.user.uid, param(req, 'id', 'ln'), req.body)));
router.post('/loans/:id/adjustments', need('adjustments.request'), async (req, res) => res.status(201).json(await adjustments.request(req.user.uid, param(req, 'id', 'ln'), req.body)));
router.get('/adjustments', need('loans.read'), async (req, res) => res.json(await adjustments.list(req.query)));
router.post('/adjustments/:adjId/decide', need('adjustments.approve'), async (req, res) => res.json(await adjustments.decide(req.user.uid, req.params.adjId, req.body)));

// cooling-off exit, restructuring and top-ups (a second admin approves; a different admin pays out a top-up)
router.get('/loans/:id/cooling-off', need('loans.read'), async (req, res) => res.json(await lifecycle.coolingOffQuoteAdmin(param(req, 'id', 'ln'))));
router.post('/loans/:id/cooling-off', need('payments.record'), async (req, res) => res.status(201).json(await lifecycle.coolingOffManual(req.user.uid, param(req, 'id', 'ln'), req.body)));
router.post('/loans/:id/restructure', need('adjustments.request'), async (req, res) => res.status(201).json(await lifecycle.requestRestructure(req.user.uid, param(req, 'id', 'ln'), req.body)));
router.get('/restructures', need('loans.read'), async (req, res) => res.json(await lifecycle.listRestructures(req.query)));
router.post('/restructures/:rstId/decide', need('adjustments.approve'), async (req, res) => res.json(await lifecycle.decideRestructure(req.user.uid, req.params.rstId, req.body)));
router.get('/top-ups', need('loans.read'), async (req, res) => res.json(await lifecycle.listTopUps(req.query)));
router.post('/top-ups/:tupId/decide', need('adjustments.approve'), async (req, res) => res.json(await lifecycle.decideTopUp(req.user.uid, req.params.tupId, req.body)));
router.post('/top-ups/:tupId/disburse', need('loans.disburse'), async (req, res) => res.json(await lifecycle.disburseTopUp(req.user.uid, req.params.tupId, req.body)));

// gateway money that needs a person: parked payments, mismatches, refunds
router.get('/payment-reviews', need('payments.reverse'), async (_req, res) => res.json(await refunds.listReviews()));
router.post('/payment-reviews/refund', need('payments.reverse'), async (req, res) => res.json(await refunds.refund(req.user.uid, req.body)));
router.post('/payment-reviews/:eventId/resolve', need('payments.reverse'), async (req, res) => res.json(await refunds.resolve(req.user.uid, req.params.eventId, req.body)));

// grievances and customer data requests
router.get('/grievances', need('grievances.manage'), async (req, res) => res.json(await compliance.listGrievances(req.query)));
router.get('/grievances/:id', need('grievances.manage'), async (req, res) => res.json(await compliance.staffGrievanceDetail(req.params.id)));
router.post('/grievances/:id/assign', need('grievances.manage'), async (req, res) => res.json(await compliance.assign(req.user.uid, req.params.id, req.body)));
router.post('/grievances/:id/messages', need('grievances.manage'), async (req, res) => res.status(201).json(await compliance.staffReply(req.user.uid, req.params.id, req.body)));
router.post('/grievances/:id/resolve', need('grievances.manage'), async (req, res) => res.json(await compliance.resolve(req.user.uid, req.params.id, req.body)));
router.post('/grievances/:id/close', need('grievances.manage'), async (req, res) => res.json(await compliance.closeGrievance(req.user.uid, req.params.id, req.body)));
router.get('/data-requests', need('users.manage'), async (req, res) => res.json(await compliance.listDataRequests(req.query)));
router.post('/data-requests/:id/decide', need('users.manage'), async (req, res) => res.json(await compliance.decideDataRequest(req.user.uid, req.params.id, req.body)));

// risk and fraud: assessments, watchlist / AML list, chargebacks
router.get('/loans/:id/risk', need('risk.read'), async (req, res) => res.json(await risk.getAssessment(param(req, 'id', 'ln'))));
router.post('/loans/:id/risk/run', need('risk.read'), async (req, res) => res.json(await risk.assess(param(req, 'id', 'ln'), { trigger: 'manual' })));
router.get('/watchlist', need('risk.read'), async (req, res) => res.json(await risk.listWatch(req.query)));
router.post('/watchlist', need('risk.manage'), async (req, res) => res.status(201).json(await risk.addWatch(req.user.uid, req.body)));
router.post('/watchlist/:fp/remove', need('risk.manage'), async (req, res) => res.json(await risk.removeWatch(req.user.uid, req.params.fp, req.body)));
router.post('/payments/:paymentId/chargeback', need('payments.reverse'), async (req, res) => res.status(201).json(await risk.openChargeback(req.user.uid, param(req, 'paymentId', 'pay'), req.body)));
router.get('/chargebacks', need('payments.reverse'), async (req, res) => res.json(await risk.listChargebacks(req.query)));
router.post('/chargebacks/:id/resolve', need('payments.reverse'), async (req, res) => res.json(await risk.resolveChargeback(req.user.uid, req.params.id, req.body)));

router.post('/staff/:id/2fa/reset', need('staff.manage'), async (req, res) => res.json(await twoFactor.reset(req.user.uid, req.params.id, req.body)));

// accounting: snapshots, trial balance, P&L, balance sheet, investor report, regulatory extracts
const csvDownload = (res, name, body) => res.set({ 'Content-Type': 'text/csv; charset=utf-8', 'Content-Disposition': `attachment; filename="${name}"` }).send(body);
router.get('/accounting/chart', need('accounting.read'), (_req, res) => res.json(accounting.chart()));
router.post('/accounting/snapshots', need('accounting.manage'), async (req, res) => res.status(201).json(await accounting.runSnapshot(req.user.uid, req.body)));
router.get('/accounting/trial-balance', need('accounting.read'), async (req, res) => res.json(await accounting.trialBalance(req.query.date)));
router.get('/accounting/pnl', need('accounting.read'), async (req, res) => res.json(await accounting.pnl(req.query.from, req.query.to)));
router.get('/accounting/balance-sheet', need('accounting.read'), async (req, res) => res.json(await accounting.balanceSheet(req.query.date)));
router.get('/accounting/investor-report', need('accounting.read'), async (req, res) => res.json(await accounting.investorReport(req.query.date)));
router.get('/accounting/exports/npa-register', need('accounting.read'), async (_req, res) => csvDownload(res, 'npa-register.csv', await accounting.npaRegisterCsv()));
router.get('/accounting/exports/loan-book', need('accounting.read'), async (_req, res) => csvDownload(res, 'loan-book.csv', await accounting.loanBookCsv()));

// messaging: templates, manual sends, delivery tracking
router.get('/message-templates', need('messaging.read'), async (_req, res) => res.json(await templates.list()));
router.get('/message-templates/:code', need('messaging.read'), async (req, res) => res.json(await templates.get(req.params.code)));
router.put('/message-templates/:code', need('messaging.manage'), async (req, res) => res.json(await templates.upsert(req.user.uid, req.params.code, req.body)));
router.post('/message-templates/:code/preview', need('messaging.read'), async (req, res) => res.json(await templates.preview(req.params.code, req.body)));
router.post('/messages/send', need('messaging.manage'), async (req, res) => res.status(201).json(await messaging.sendManual(req.user.uid, req.body)));
router.get('/message-deliveries', need('messaging.read'), async (req, res) => res.json(await messaging.listDeliveries(req.query)));
router.get('/message-deliveries/stats', need('messaging.read'), async (req, res) => res.json(await messaging.stats(req.query.days)));

// bank-statement reconciliation: upload the bank CSV (text/csv body, ?label=<account>), match, resolve what is left
router.post('/reconciliation/imports', need('payments.record'), express.text({ type: ['text/csv', 'text/plain'], limit: '2mb' }), async (req, res) => res.status(201).json(await reconciliation.importStatement(req.user.uid, req.body, req.query.label)));
router.get('/reconciliation/imports', need('accounting.read'), async (_req, res) => res.json(await reconciliation.list()));
router.get('/reconciliation/imports/:impId', need('accounting.read'), async (req, res) => res.json(await reconciliation.get(req.params.impId, req.query)));
router.post('/reconciliation/imports/:impId/rematch', need('payments.record'), async (req, res) => res.json(await reconciliation.rematch(req.user.uid, req.params.impId)));
router.post('/reconciliation/imports/:impId/lines/:n/resolve', need('payments.record'), async (req, res) => res.json(await reconciliation.resolve(req.user.uid, req.params.impId, req.params.n, req.body)));

// auto-debit mandates and instalment debits
router.get('/mandates', need('loans.read'), async (req, res) => res.json(await mandates.list(req.query)));
router.get('/mandate-debits', need('loans.read'), async (req, res) => res.json(await mandates.listDebits(req.query)));
router.post('/mandates/:mndId/cancel', need('payments.record'), async (req, res) => res.json(await mandates.cancelAdmin(req.user.uid, req.params.mndId, req.body)));
router.post('/loans/:id/mandate/debit', need('payments.record'), async (req, res) => res.status(201).json(await mandates.presentNow(req.user.uid, param(req, 'id', 'ln'))));

// reports builder: pick a dataset, columns, filters and a grouping; run as JSON or CSV; save to run again
router.get('/reports/datasets', need('reports.read'), (_req, res) => res.json(reports.datasets()));
router.post('/reports/run', need('reports.read'), async (req, res) => {
  const csv = req.query.format === 'csv';
  const result = await reports.runAudited(req.user.uid, req.body, { csv });
  return csv ? csvDownload(res, 'report.csv', reports.csvOf(result)) : res.json(result);
});
router.get('/reports', need('reports.read'), async (_req, res) => res.json(await reports.list()));
router.post('/reports', need('reports.manage'), async (req, res) => res.status(201).json(await reports.save(req.user.uid, req.body)));
router.get('/reports/:rptId', need('reports.read'), async (req, res) => res.json(await reports.get(req.params.rptId)));
router.put('/reports/:rptId', need('reports.manage'), async (req, res) => res.json(await reports.save(req.user.uid, req.body, req.params.rptId)));
router.post('/reports/:rptId/run', need('reports.read'), async (req, res) => {
  const csv = req.query.format === 'csv';
  const result = await reports.runSaved(req.user.uid, req.params.rptId, { csv });
  return csv ? csvDownload(res, 'report.csv', reports.csvOf(result)) : res.json(result);
});

// help content and referral rewards
// Home banners (customer carousel). The picture is sent as the raw request body (image/jpeg, png or webp).
router.get('/banners', need('loans.read'), async (_req, res) => res.json(await banners.adminList()));
router.post('/banners', need('content.manage'), async (req, res) => res.status(201).json(await banners.create(req.user.uid, req.body)));
router.put('/banners/:id', need('content.manage'), async (req, res) => res.json(await banners.update(req.user.uid, req.params.id, req.body)));
router.delete('/banners/:id', need('content.manage'), async (req, res) => res.json(await banners.remove(req.user.uid, req.params.id)));
router.put('/banners/:id/image', need('content.manage'), express.raw({ type: () => true, limit: banners.MAX_IMAGE_BYTES + 1024 }),
  async (req, res) => res.json(await banners.setImage(req.user.uid, req.params.id, req.body)));
router.get('/faq', need('loans.read'), async (_req, res) => res.json(await faq.adminList()));
router.post('/faq', need('content.manage'), async (req, res) => res.status(201).json(await faq.create(req.user.uid, req.body)));
router.put('/faq/:id', need('content.manage'), async (req, res) => res.json(await faq.replace(req.user.uid, req.params.id, req.body)));
router.post('/faq/:id/publish', need('content.manage'), async (req, res) => res.json(await faq.setPublished(req.user.uid, req.params.id, req.body)));
router.get('/referral-rewards', need('loans.read'), async (req, res) => res.json(await rewards.list(req.query)));
router.post('/referral-rewards/:rwdId/decide', need('payments.record'), async (req, res) => res.json(await rewards.decide(req.user.uid, req.params.rwdId, req.body)));

// agent field performance
router.get('/agents/:id/performance', need('loans.read'), async (req, res) => res.json(await field.performance(req.params.id, req.query.month)));
router.put('/agents/:id/targets', need('agents.manage'), async (req, res) => res.json(await field.setTarget(req.user.uid, req.params.id, req.body)));
router.get('/loans/:id/contact-history', need('loans.read'), async (req, res) => res.json(await field.history(param(req, 'id', 'ln'))));

// operations
router.get('/system/jobs', need('config.manage'), async (_req, res) => res.json(await ops.jobHealth(jobs.schedule)));
router.get('/config', need('config.manage'), async (_req, res) => res.json(await ops.adminConfig()));
router.put('/config/flags/:name', need('config.manage'), async (req, res) => res.json(await ops.setFlag(req.user.uid, req.params.name, req.body)));
router.get('/config/lending-policy', need('loans.read'), async (_req, res) => res.json(await ops.lendingPolicy()));
router.put('/config/lending-policy', need('config.manage'), async (req, res) => res.json(await ops.setLendingPolicy(req.user.uid, req.body)));
router.put('/config/grievance-officer', need('config.manage'), async (req, res) => res.json(await ops.setGrievanceOfficer(req.user.uid, req.body)));
router.put('/config/min-version', need('config.manage'), async (req, res) => res.json(await ops.setMinVersion(req.user.uid, req.body)));

module.exports = router;
