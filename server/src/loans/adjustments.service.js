// Phase 4 M11–M13: money adjustments on an ACTIVE loan.
//   late fees      daily job adds one fee per overdue instalment after the grace days (policy: ops.lendingPolicy), never compounding.
//                  The fee is added to the instalment's duePaise (lateFeePaise records it), so every payment, receipt and closure
//                  rule works unchanged.
//   foreclosure    early closure: a quote (rebate on future interest, optional fee on remaining principal), then ONE payment of
//                  the quoted amount closes the loan. Online: the quote is stored on the payment order and applied only if the
//                  loan still owes what it owed at quote time. Office: recorded manually with a bank reference.
//   waivers        maker-checker: one admin requests a waiver (or a write-off), a different admin approves. A waiver lowers what
//                  is due, oldest instalment first; one that reaches zero closes the loan. A write-off closes it as `written_off`.
//   adjustment_requests/{adj_…} = { adjId, loanId, uid, kind: waiver|write_off, amountPaise, reason, status: pending|approved|rejected,
//                                   requestedBy, decidedBy, decidedAt, decisionNote, createdAt }
//   adjustment_locks/{loanId}   at most one pending request per loan
const { z } = require('zod');
const { db } = require('../config/firebase');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { notifyCustomer, notifyAdmins } = require('../lib/notify');
const { bump } = require('../lib/versioned');
const { fsm, terminalFields } = require('./loan.fsm');
const lending = require('./lending');
const ops = require('../ops/ops.service');
const payments = require('./payments.service');
const documents = require('../documents/document.service');
const { dto } = require('../security/dto');
const { newId, ID, loanRef, timeline, istDate } = require('./common');
const { ownedLoan } = require('./application.service');

const { installmentsOf, summarize, statusOf, closeEffects, RETRIES } = payments;
const sortedInsts = (snap) => snap.docs.map((d) => ({ ref: d.ref, ...d.data() })).sort((a, b) => a.n - b.n);
const owing = (i) => i.duePaise - i.paidPaise;

// ── late fees ──
async function feeLoan(loanId, policy, now) {
  const today = istDate(now);
  const cutoff = istDate(new Date(now.getTime() - policy.graceDays * 864e5)); // fee once today > dueDate + graceDays
  return db().runTransaction(async (tx) => {
    const [loanSnap, instSnap] = await Promise.all([tx.get(loanRef(loanId)), tx.get(installmentsOf(loanId))]);
    const loan = loanSnap.data();
    if (!loan || loan.status !== 'ACTIVE') return 0;
    const insts = sortedInsts(instSnap);
    const fee = Math.min(policy.flatPaise, policy.capPaise);
    const late = insts.filter((i) => owing(i) > 0 && i.dueDate < cutoff && i.dueDate < today && i.lateFeePaise === undefined);
    if (!late.length || fee <= 0) return 0;
    for (const i of late) {
      i.duePaise += fee; i.lateFeePaise = fee;
      tx.update(i.ref, { duePaise: i.duePaise, lateFeePaise: fee, lateFeeAt: now });
    }
    bump(tx, loanRef(loanId), loan, { summary: { ...loan.summary, ...summarize(insts, now) } }, { now });
    timeline(tx, loanId, 'late_fee', 'A late fee was added', now);
    notifyCustomer(tx, loan.uid, { type: 'late_fee_applied', requestId: loanId, title: 'Late fee added', body: 'A late fee was added to an overdue instalment. Open your loan for details.' });
    audit(tx, { type: 'late_fee_applied', uid: 'late-fee-job', meta: { loanId, instalments: late.map((i) => i.n), feePaise: fee } });
    return late.length;
  }, RETRIES);
}

// Daily job: returns how many instalments were charged. Resumable: a charged instalment is never charged twice.
async function applyLateFees(now = new Date()) {
  const policy = (await ops.lendingPolicy()).lateFee;
  if (!policy.enabled) return 0;
  let n = 0;
  let last = null;
  for (;;) { // ponytail: pages of 200 overdue loans through the whole set; fine to a few thousand overdue loans per run
    let q = db().collection('loans').where('status', '==', 'ACTIVE').where('summary.overdue', '==', true).orderBy('summary.nextDueDate').limit(200);
    if (last) q = q.startAfter(last);
    const snap = await q.get();
    for (const d of snap.docs) n += await feeLoan(d.id, policy, now);
    if (snap.size < 200) return n;
    last = snap.docs[snap.size - 1];
  }
}

// ── foreclosure ──
// Pure: what closing now costs. Future instalments = untouched and not yet due. Interest is spread evenly over the schedule.
function quoteForeclosure(loan, insts, policy, now = new Date()) {
  if (!policy.enabled) throw new AppError(409, 'FORECLOSURE_DISABLED');
  const paidCount = insts.filter((i) => owing(i) <= 0).length;
  if (paidCount < policy.minPaidInstalments) throw new AppError(409, 'FORECLOSURE_TOO_EARLY', 'too early', { minPaidInstalments: policy.minPaidInstalments });
  const outstandingPaise = insts.reduce((s, i) => s + owing(i), 0);
  if (outstandingPaise <= 0) throw new AppError(409, 'LOAN_NOT_ACTIVE');
  const today = istDate(now);
  const future = insts.filter((i) => i.paidPaise === 0 && i.dueDate > today);
  const perInstalmentInterest = Math.floor((loan.quote?.interestPaise ?? 0) / insts.length);
  const futureInterest = Math.min(future.length * perInstalmentInterest, future.reduce((s, i) => s + i.duePaise, 0));
  const rebatePaise = Math.floor((futureInterest * policy.rebateBps) / 10000);
  const feePaise = Math.floor((Math.max(0, outstandingPaise - futureInterest) * policy.feeBps) / 10000);
  const adjustments = [];
  if (rebatePaise > 0 && future.length) {
    const each = Math.floor(rebatePaise / future.length);
    future.forEach((i, k) => adjustments.push({ n: i.n, deltaPaise: -(each + (k === 0 ? rebatePaise - each * future.length : 0)) }));
  }
  if (feePaise > 0) {
    const lastOpen = [...insts].reverse().find((i) => owing(i) > 0);
    adjustments.push({ n: lastOpen.n, deltaPaise: feePaise });
  }
  return { outstandingPaise, rebatePaise, feePaise, payablePaise: outstandingPaise - rebatePaise + feePaise, adjustments, asOf: now.toISOString() };
}

const quoteView = dto({ outstandingPaise: true, rebatePaise: true, feePaise: true, payablePaise: true, asOf: true });

async function loadForQuote(loan) {
  const insts = (await installmentsOf(loan.loanId).orderBy('n', 'asc').get()).docs.map((d) => d.data());
  return quoteForeclosure(loan, insts, (await ops.lendingPolicy()).prepayment);
}

async function foreclosureQuoteOwn(uid, loanId) {
  const loan = await ownedLoan(uid, loanId);
  if (loan.status !== 'ACTIVE') throw new AppError(409, 'LOAN_NOT_ACTIVE');
  return quoteView(await loadForQuote(loan));
}

// Opens the payment order for the quote (the customer pays this exact amount to close the loan).
async function foreclosureOrderOwn(uid, loanId) {
  const loan = await ownedLoan(uid, loanId);
  if (loan.status !== 'ACTIVE') throw new AppError(409, 'LOAN_NOT_ACTIVE');
  const q = await loadForQuote(loan);
  const order = await payments.openOrder(loan, q.payablePaise, { foreclosure: { outstandingPaise: q.outstandingPaise, adjustments: q.adjustments } });
  return { ...order, quote: quoteView(q) };
}

const manualForecloseSchema = z.object({ channel: z.enum(['bank_transfer', 'upi', 'cash_deposit']), reference: payments.referenceSchema }).strict();

async function foreclosureQuoteAdmin(loanId) {
  const loan = (await loanRef(loanId).get()).data();
  if (!loan) throw new AppError(404, 'NOT_FOUND');
  if (loan.status !== 'ACTIVE') throw new AppError(409, 'LOAN_NOT_ACTIVE');
  return quoteView(await loadForQuote(loan));
}

// The office received the quoted amount (bank transfer etc.): one transaction applies the rebate/fee, records the payment, closes the loan.
async function forecloseManual(adminId, loanId, raw) {
  const b = manualForecloseSchema.parse(raw);
  const loan = (await loanRef(loanId).get()).data();
  if (!loan) throw new AppError(404, 'NOT_FOUND');
  if (loan.status !== 'ACTIVE') throw new AppError(409, 'LOAN_NOT_ACTIVE');
  const q = await loadForQuote(loan);
  const out = await db().runTransaction((tx) => payments.applyInTx(tx, {
    loanId, amountPaise: q.payablePaise, channel: b.channel, reference: b.reference, recordedBy: { role: 'admin', uid: adminId },
    adjust: payments.foreclosureAdjust({ outstandingPaise: q.outstandingPaise, adjustments: q.adjustments }), mustClose: true,
  }), RETRIES);
  return { paymentId: out.paymentId, receiptNo: out.receiptNo, closed: out.closed, payablePaise: q.payablePaise };
}

// ── waivers & write-offs (maker-checker) ──
const adjView = dto({ adjId: true, loanId: true, kind: true, amountPaise: true, reason: true, status: true, requestedBy: true, decidedBy: true, decisionNote: true, createdAt: true, decidedAt: true });
const reqSchema = z.object({ kind: z.enum(['waiver', 'write_off']), amountPaise: z.number().int().min(1).optional(), reason: z.string().trim().min(10).max(500) }).strict()
  .refine((v) => (v.kind === 'waiver') === (v.amountPaise !== undefined), { message: 'a waiver needs amountPaise; a write-off must not have one', path: ['amountPaise'] });

async function request(adminId, loanId, raw) {
  const b = reqSchema.parse(raw);
  const adjId = newId('adj');
  await db().runTransaction(async (tx) => {
    const [loanSnap, lock] = await Promise.all([tx.get(loanRef(loanId)), tx.get(db().doc(`adjustment_locks/${loanId}`))]);
    if (!loanSnap.exists) throw new AppError(404, 'NOT_FOUND');
    const loan = loanSnap.data();
    if (loan.status !== 'ACTIVE') throw new AppError(409, 'LOAN_NOT_ACTIVE');
    if (lock.exists) throw new AppError(409, 'ADJUSTMENT_PENDING');
    if (b.kind === 'waiver' && b.amountPaise > loan.summary.outstandingPaise) throw new AppError(422, 'AMOUNT_EXCEEDS_OUTSTANDING');
    if (b.kind === 'write_off' && !loan.summary.overdue) throw new AppError(409, 'WRITE_OFF_NEEDS_OVERDUE');
    const now = new Date();
    tx.create(db().doc(`adjustment_requests/${adjId}`), { adjId, loanId, uid: loan.uid, kind: b.kind, amountPaise: b.amountPaise ?? loan.summary.outstandingPaise, reason: b.reason, status: 'pending', requestedBy: adminId, createdAt: now });
    tx.create(db().doc(`adjustment_locks/${loanId}`), { adjId, at: now });
    notifyAdmins(tx, { type: 'adjustment_requested', requestId: loanId, title: 'Approval needed', body: 'A waiver or write-off is waiting for a second approver.' });
    audit(tx, { type: 'adjustment_requested', uid: adminId, meta: { loanId, adjId, kind: b.kind, amountPaise: b.amountPaise ?? null } });
  });
  return { adjId, status: 'pending' };
}

const decideSchema = z.object({ approve: z.boolean(), note: z.string().trim().min(3).max(300) }).strict();

async function decide(adminId, adjId, raw) {
  if (typeof adjId !== 'string' || !ID('adj').test(adjId)) throw new AppError(404, 'NOT_FOUND');
  const b = decideSchema.parse(raw);
  return db().runTransaction(async (tx) => {
    const adjRef = db().doc(`adjustment_requests/${adjId}`);
    const adjSnap = await tx.get(adjRef);
    if (!adjSnap.exists) throw new AppError(404, 'NOT_FOUND');
    const adj = adjSnap.data();
    if (adj.status !== 'pending') throw new AppError(409, 'ALREADY_DECIDED');
    if (adj.requestedBy === adminId) throw new AppError(403, 'FOUR_EYES'); // the requester cannot approve their own request
    const [loanSnap, instSnap] = await Promise.all([tx.get(loanRef(adj.loanId)), tx.get(installmentsOf(adj.loanId))]);
    const loan = loanSnap.data();
    const lp = await lending.read(tx, loan.uid);
    const now = new Date();
    const finish = (status) => {
      tx.update(adjRef, { status, decidedBy: adminId, decidedAt: now, decisionNote: b.note });
      tx.delete(db().doc(`adjustment_locks/${adj.loanId}`));
      audit(tx, { type: `adjustment_${status}`, uid: adminId, meta: { loanId: adj.loanId, adjId, kind: adj.kind, amountPaise: adj.amountPaise } });
      return { adjId, status };
    };
    if (!b.approve) return finish('rejected');
    if (loan.status !== 'ACTIVE') throw new AppError(409, 'LOAN_NOT_ACTIVE');
    const insts = sortedInsts(instSnap);
    const outstanding = insts.reduce((s, i) => s + owing(i), 0);

    if (adj.kind === 'waiver') {
      if (adj.amountPaise > outstanding) throw new AppError(409, 'AMOUNT_EXCEEDS_OUTSTANDING');
      let left = adj.amountPaise;
      for (const i of insts) {
        const cut = Math.min(left, owing(i));
        if (cut <= 0) continue;
        i.duePaise -= cut; i.waivedPaise = (i.waivedPaise || 0) + cut; i.status = statusOf(i); left -= cut;
        tx.update(i.ref, { duePaise: i.duePaise, waivedPaise: i.waivedPaise, status: i.status });
      }
      const summary = { ...loan.summary, ...summarize(insts, now) };
      const closed = summary.outstandingPaise === 0;
      const patch = { summary };
      if (closed) {
        const docs = documents.enqueue(tx, loan, [{ type: 'closure_certificate' }], now);
        Object.assign(patch, { ...docs.patch, closureDocId: docs.ids[0], status: fsm.assert(loan.status, 'close'), closedAt: now, closedAs: 'waived', ...terminalFields(now) });
        closeEffects(tx, loan, lp, now, { how: 'Loan closed after a waiver' });
      }
      bump(tx, loanRef(adj.loanId), loan, patch, { now });
      timeline(tx, adj.loanId, 'waiver', 'An amount was waived', now);
      notifyCustomer(tx, loan.uid, { type: 'loan_adjusted', requestId: adj.loanId, title: 'Loan updated', body: 'An amount on your loan was waived. Open your loan for details.' });
      return { ...finish('approved'), closed };
    }

    // write-off: the loan closes as written off; the customer stays locked out of new loans until staff reset them.
    for (const i of insts) if (owing(i) > 0) tx.update(i.ref, { status: 'written_off', writtenOffPaise: owing(i) });
    bump(tx, loanRef(adj.loanId), loan, {
      status: fsm.assert(loan.status, 'close'), closedAt: now, closedAs: 'written_off', ...terminalFields(now),
      summary: { ...loan.summary, outstandingPaise: 0, writtenOffPaise: outstanding, overdue: false, nextDueDate: null },
    }, { now });
    if (loan.assignmentId) tx.update(db().doc(`agent_assignments/${loan.assignmentId}`), { status: 'ended', endedAt: now, endedBy: adminId, endReason: 'Loan written off' });
    timeline(tx, adj.loanId, 'written_off', 'The loan was closed as written off', now);
    notifyCustomer(tx, loan.uid, { type: 'loan_adjusted', requestId: adj.loanId, title: 'Loan updated', body: 'Your loan was closed. Open your loan for details.' });
    return { ...finish('approved'), closed: true };
  }, RETRIES);
}

async function list(query) {
  const q = z.object({ status: z.enum(['pending', 'approved', 'rejected']).optional(), loanId: z.string().regex(ID('ln')).optional() }).strict().parse(query ?? {});
  let ref = db().collection('adjustment_requests');
  if (q.status) ref = ref.where('status', '==', q.status);
  if (q.loanId) ref = ref.where('loanId', '==', q.loanId);
  return { adjustments: (await ref.orderBy('createdAt', 'desc').limit(100).get()).docs.map((d) => adjView(d.data())) };
}

module.exports = { applyLateFees, quoteForeclosure, foreclosureQuoteOwn, foreclosureOrderOwn, foreclosureQuoteAdmin, forecloseManual, request, decide, list };
