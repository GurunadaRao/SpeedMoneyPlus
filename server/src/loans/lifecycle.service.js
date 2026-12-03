// Loan changes after payout (B8–B11).
//   cooling-off   exit within `coolingOff.days` of payout: pay back the principal plus interest for the days held, nothing more.
//                 Reuses the foreclosure payment path (one payment closes the loan, closedAs: 'cooling_off').
//   restructure   maker-checker: one admin proposes extra instalments, a different admin approves. The unpaid balance (open late
//                 fees waived) is re-spread over a new, longer schedule; the old open instalments are marked `restructured`.
//                 restructure_requests/{rst_…}, restructure_locks/{loanId} (one pending request per loan)
//   top-up        extra principal on a loan in good standing: the customer asks, one admin approves, a DIFFERENT admin records
//                 the payout (UTR). The amount plus interest for the remaining instalments is added to the open instalments.
//                 topup_requests/{tup_…}, topup_locks/{loanId}
const { z } = require('zod');
const config = require('../config');
const { db } = require('../config/firebase');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { notifyCustomer, notifyAdmins } = require('../lib/notify');
const { bump } = require('../lib/versioned');
const { dto } = require('../security/dto');
const { splitEvenly, buildSchedule } = require('../finance');
const ops = require('../ops/ops.service');
const payments = require('./payments.service');
const { newId, ID, loanRef, timeline, istDate } = require('./common');
const { ownedLoan } = require('./application.service');

const { installmentsOf, summarize, statusOf, RETRIES } = payments;
const owing = (i) => i.duePaise - i.paidPaise;
const sum = (xs) => xs.reduce((s, x) => s + x, 0);
const sorted = (snap) => snap.docs.map((d) => ({ ref: d.ref, ...d.data() })).sort((a, b) => a.n - b.n);
const dayNo = (iso) => Date.parse(`${iso}T00:00:00Z`) / 864e5;
const asDate = (v) => (v?.toDate ? v.toDate() : v);
const bps = (a, b) => Math.floor((a * b + 5000) / 10000);
const instRef = (loanId, n) => db().doc(`loan_schedules/${loanId}/installments/${n}`);
const idParam = (id, prefix) => { if (typeof id !== 'string' || !ID(prefix).test(id)) throw new AppError(404, 'NOT_FOUND'); return id; };
const loadInsts = async (loanId) => (await installmentsOf(loanId).orderBy('n', 'asc').get()).docs.map((d) => d.data());
const adminLoan = async (loanId) => {
  const loan = (await loanRef(loanId).get()).data();
  if (!loan) throw new AppError(404, 'NOT_FOUND');
  return loan;
};

// ── cooling-off ──
// Pure. Interest is the loan's interest spread evenly over tenure days (30-day months) for the days held.
function quoteCoolingOff(loan, insts, policy, now = new Date()) {
  if (!policy.enabled) throw new AppError(409, 'COOLING_OFF_DISABLED');
  if (loan.status !== 'ACTIVE') throw new AppError(409, 'LOAN_NOT_ACTIVE');
  const paidOn = istDate(asDate(loan.disbursement.disbursedAt));
  const daysHeld = dayNo(istDate(now)) - dayNo(paidOn);
  if (daysHeld > policy.days) throw new AppError(409, 'COOLING_OFF_ENDED');
  const principalPaise = loan.terms.principalPaise;
  const interestPaise = Math.min(loan.quote.interestPaise, Math.floor((loan.quote.interestPaise * daysHeld) / (loan.terms.tenureMonths * 30)));
  const paidPaise = sum(insts.map((i) => i.paidPaise));
  const payablePaise = principalPaise + interestPaise - paidPaise;
  if (payablePaise <= 0) throw new AppError(409, 'COOLING_OFF_NOTHING_DUE');
  const outstandingPaise = sum(insts.map(owing));
  let cut = outstandingPaise - payablePaise; // taken off the last instalments first
  const adjustments = [];
  for (const i of [...insts].reverse()) {
    const take = Math.min(cut, owing(i));
    if (take > 0) { adjustments.push({ n: i.n, deltaPaise: -take }); cut -= take; }
  }
  const windowEndsOn = new Date(Date.parse(`${paidOn}T00:00:00Z`) + policy.days * 864e5).toISOString().slice(0, 10);
  return { principalPaise, interestPaise, payablePaise, outstandingPaise, daysHeld, windowEndsOn, adjustments };
}

const coolingView = dto({ principalPaise: true, interestPaise: true, payablePaise: true, daysHeld: true, windowEndsOn: true });
const coolingFor = async (loan) => quoteCoolingOff(loan, await loadInsts(loan.loanId), (await ops.lendingPolicy()).coolingOff);
const coolingPlan = (q) => ({ outstandingPaise: q.outstandingPaise, adjustments: q.adjustments, closedAs: 'cooling_off' });

async function coolingOffQuoteOwn(uid, loanId) {
  return coolingView(await coolingFor(await ownedLoan(uid, loanId)));
}

async function coolingOffOrderOwn(uid, loanId) {
  const loan = await ownedLoan(uid, loanId);
  const q = await coolingFor(loan);
  const order = await payments.openOrder(loan, q.payablePaise, { foreclosure: coolingPlan(q) });
  return { ...order, quote: coolingView(q) };
}

async function coolingOffQuoteAdmin(loanId) {
  return coolingView(await coolingFor(await adminLoan(loanId)));
}

const manualSchema = z.object({ channel: z.enum(['bank_transfer', 'upi', 'cash_deposit']), reference: payments.referenceSchema }).strict();

async function coolingOffManual(adminId, loanId, raw) {
  const b = manualSchema.parse(raw);
  const q = await coolingFor(await adminLoan(loanId));
  const out = await db().runTransaction((tx) => payments.applyInTx(tx, {
    loanId, amountPaise: q.payablePaise, channel: b.channel, reference: b.reference, recordedBy: { role: 'admin', uid: adminId },
    adjust: payments.foreclosureAdjust(coolingPlan(q)), mustClose: true, closedAs: 'cooling_off',
  }), RETRIES);
  return { paymentId: out.paymentId, receiptNo: out.receiptNo, closed: out.closed, payablePaise: q.payablePaise };
}

// ── restructuring ──
const rstView = dto({ rstId: true, loanId: true, extraInstalments: true, reason: true, status: true, outstandingPaise: true, requestedBy: true, decidedBy: true, decisionNote: true, createdAt: true, decidedAt: true });
const rstSchema = z.object({ extraInstalments: z.number().int().min(1).max(36), reason: z.string().trim().min(10).max(500) }).strict();

async function requestRestructure(adminId, loanId, raw) {
  const b = rstSchema.parse(raw);
  const policy = (await ops.lendingPolicy()).restructure;
  if (!policy.enabled) throw new AppError(409, 'RESTRUCTURE_DISABLED');
  if (b.extraInstalments > policy.maxExtraInstalments) throw new AppError(422, 'EXTENSION_TOO_LONG', undefined, { max: policy.maxExtraInstalments });
  const rstId = newId('rst');
  await db().runTransaction(async (tx) => {
    const [snap, lock] = await Promise.all([tx.get(loanRef(loanId)), tx.get(db().doc(`restructure_locks/${loanId}`))]);
    if (!snap.exists) throw new AppError(404, 'NOT_FOUND');
    const loan = snap.data();
    if (loan.status !== 'ACTIVE') throw new AppError(409, 'LOAN_NOT_ACTIVE');
    if (lock.exists) throw new AppError(409, 'RESTRUCTURE_PENDING');
    if ((loan.restructureCount || 0) >= policy.maxPerLoan) throw new AppError(409, 'RESTRUCTURE_LIMIT');
    const now = new Date();
    tx.create(db().doc(`restructure_requests/${rstId}`), {
      rstId, loanId, uid: loan.uid, extraInstalments: b.extraInstalments, reason: b.reason, status: 'pending',
      outstandingPaise: loan.summary.outstandingPaise, requestedBy: adminId, createdAt: now,
    });
    tx.create(db().doc(`restructure_locks/${loanId}`), { rstId, at: now });
    notifyAdmins(tx, { type: 'restructure_requested', requestId: loanId, title: 'Approval needed', body: 'A loan restructure is waiting for a second approver.' });
    audit(tx, { type: 'restructure_requested', uid: adminId, meta: { loanId, rstId, extraInstalments: b.extraInstalments } });
  });
  return { rstId, status: 'pending' };
}

const decideSchema = z.object({ approve: z.boolean(), note: z.string().trim().min(3).max(300) }).strict();

async function decideRestructure(adminId, rstId, raw) {
  idParam(rstId, 'rst');
  const b = decideSchema.parse(raw);
  return db().runTransaction(async (tx) => {
    const rstRef = db().doc(`restructure_requests/${rstId}`);
    const rstSnap = await tx.get(rstRef);
    if (!rstSnap.exists) throw new AppError(404, 'NOT_FOUND');
    const rst = rstSnap.data();
    if (rst.status !== 'pending') throw new AppError(409, 'ALREADY_DECIDED');
    if (rst.requestedBy === adminId) throw new AppError(403, 'FOUR_EYES');
    const [loanSnap, instSnap] = await Promise.all([tx.get(loanRef(rst.loanId)), tx.get(installmentsOf(rst.loanId))]);
    const loan = loanSnap.data();
    const now = new Date();
    const finish = (status, extra = {}) => {
      tx.update(rstRef, { status, decidedBy: adminId, decidedAt: now, decisionNote: b.note, ...extra });
      tx.delete(db().doc(`restructure_locks/${rst.loanId}`));
      audit(tx, { type: `restructure_${status}`, uid: adminId, meta: { loanId: rst.loanId, rstId } });
      return { rstId, status };
    };
    if (!b.approve) return finish('rejected');
    if (loan.status !== 'ACTIVE') throw new AppError(409, 'LOAN_NOT_ACTIVE');

    const insts = sorted(instSnap);
    const open = insts.filter((i) => owing(i) > 0);
    if (!open.length) throw new AppError(409, 'LOAN_NOT_ACTIVE');
    // Open late fees are waived: they are penal and not part of the restructured balance.
    const waived = (i) => Math.min(owing(i), i.lateFeePaise || 0);
    const balance = sum(open.map((i) => owing(i) - waived(i)));
    const amounts = splitEvenly(balance, open.length + rst.extraInstalments);
    const maxN = insts[insts.length - 1].n;
    // The respread instalments stay on the customer's signed EMI day(s), starting next month (old loans: one period on).
    const plan = loan.emiPlan ? { days: loan.emiPlan.days, start: 'next_month' } : null;
    const fresh = buildSchedule(istDate(now), loan.terms.frequency, amounts, plan).map((i) => ({ ...i, n: maxN + i.n, status: 'due', restructuredFrom: rstId }));
    for (const i of open) {
      const left = owing(i);
      tx.update(i.ref, { duePaise: i.paidPaise, status: 'restructured', restructuredPaise: left, lateFeePaise: 0, lateFeeWaivedPaise: waived(i) });
      i.duePaise = i.paidPaise; i.status = 'restructured';
    }
    for (const f of fresh) tx.create(instRef(rst.loanId, f.n), f);
    bump(tx, loanRef(rst.loanId), loan, {
      summary: { ...loan.summary, ...summarize([...insts, ...fresh], now) }, restructureCount: (loan.restructureCount || 0) + 1, lastRestructuredAt: now,
    }, { now });
    timeline(tx, rst.loanId, 'restructured', 'Your repayment schedule was changed', now);
    notifyCustomer(tx, loan.uid, { type: 'loan_restructured', requestId: rst.loanId, title: 'Repayment schedule changed', body: 'Your instalments were rearranged. Open your loan to see the new schedule.' });
    return { ...finish('approved', { balancePaise: balance, newInstalments: fresh.length }), balancePaise: balance, newInstalments: fresh.length };
  }, RETRIES);
}

async function listRestructures(query) {
  const q = z.object({ status: z.enum(['pending', 'approved', 'rejected']).optional(), loanId: z.string().regex(ID('ln')).optional() }).strict().parse(query ?? {});
  let ref = db().collection('restructure_requests');
  if (q.status) ref = ref.where('status', '==', q.status);
  if (q.loanId) ref = ref.where('loanId', '==', q.loanId);
  return { restructures: (await ref.orderBy('createdAt', 'desc').limit(100).get()).docs.map((d) => rstView(d.data())) };
}

// ── top-up ──
const tupView = dto({ tupId: true, loanId: true, amountPaise: true, interestPaise: true, feePaise: true, netPaise: true, status: true, decidedBy: true, decisionNote: true, disbursedAt: true, createdAt: true });

// Pure. Returns null when allowed, else the reason code.
function topUpBlock(loan, insts, policy) {
  if (!policy.enabled) return 'TOPUP_DISABLED';
  if (loan.status !== 'ACTIVE') return 'LOAN_NOT_ACTIVE';
  if (loan.summary.overdue) return 'LOAN_OVERDUE';
  if (!insts.some((i) => owing(i) > 0)) return 'LOAN_NOT_ACTIVE';
  if (insts.filter((i) => i.status === 'paid').length < policy.minPaidInstalments) return 'TOPUP_TOO_EARLY';
  return null;
}

// Pure. Interest = the loan's flat rate scaled to the instalments still to come.
function topUpOffer(loan, insts, policy, amountPaise) {
  const remaining = insts.filter((i) => owing(i) > 0).length;
  const total = loan.quote.instalments.length;
  const interestPaise = bps(amountPaise, Math.floor((loan.terms.flatRateBps * Math.min(remaining, total)) / total));
  const feePaise = bps(amountPaise, policy.feeBps);
  return { amountPaise, interestPaise, feePaise, netPaise: amountPaise - feePaise };
}

async function topUpOwn(uid, loanId) {
  const loan = await ownedLoan(uid, loanId);
  const policy = (await ops.lendingPolicy()).topUp;
  const [insts, last, lock] = await Promise.all([loadInsts(loanId), db().collection('topup_requests').where('loanId', '==', loanId).orderBy('createdAt', 'desc').limit(1).get(), db().doc(`topup_locks/${loanId}`).get()]);
  const reason = topUpBlock(loan, insts, policy) ?? (lock.exists ? 'TOPUP_PENDING' : null);
  return { eligible: !reason, reason, minPaise: policy.minPaise, maxPaise: policy.maxPaise, feeBps: policy.feeBps, request: last.docs[0] ? tupView(last.docs[0].data()) : null };
}

const tupSchema = z.object({ amountPaise: z.number().int().min(1) }).strict();

async function requestTopUp(uid, loanId, raw) {
  const b = tupSchema.parse(raw);
  const policy = (await ops.lendingPolicy()).topUp;
  if (b.amountPaise < policy.minPaise || b.amountPaise > policy.maxPaise) throw new AppError(422, 'AMOUNT_OUT_OF_RANGE', undefined, { minPaise: policy.minPaise, maxPaise: policy.maxPaise });
  const tupId = newId('tup');
  await db().runTransaction(async (tx) => {
    const [snap, lock, instSnap] = await Promise.all([tx.get(loanRef(loanId)), tx.get(db().doc(`topup_locks/${loanId}`)), tx.get(installmentsOf(loanId))]);
    if (!snap.exists || snap.data().uid !== uid || snap.data().deletedAt) throw new AppError(404, 'NOT_FOUND');
    const loan = snap.data();
    const block = topUpBlock(loan, sorted(instSnap), policy);
    if (block) throw new AppError(409, block);
    if (lock.exists) throw new AppError(409, 'TOPUP_PENDING');
    const now = new Date();
    tx.create(db().doc(`topup_requests/${tupId}`), { tupId, loanId, uid, amountPaise: b.amountPaise, status: 'pending', createdAt: now });
    tx.create(db().doc(`topup_locks/${loanId}`), { tupId, at: now });
    notifyAdmins(tx, { type: 'topup_requested', requestId: loanId, title: 'Top-up requested', body: 'A customer asked for a top-up on their loan.' });
    audit(tx, { type: 'topup_requested', uid, meta: { loanId, tupId, amountPaise: b.amountPaise } });
  });
  return { tupId, status: 'pending' };
}

async function decideTopUp(adminId, tupId, raw) {
  idParam(tupId, 'tup');
  const b = decideSchema.parse(raw);
  const policy = (await ops.lendingPolicy()).topUp;
  return db().runTransaction(async (tx) => {
    const tupRef = db().doc(`topup_requests/${tupId}`);
    const tupSnap = await tx.get(tupRef);
    if (!tupSnap.exists) throw new AppError(404, 'NOT_FOUND');
    const tup = tupSnap.data();
    if (tup.status !== 'pending') throw new AppError(409, 'ALREADY_DECIDED');
    const [loanSnap, instSnap] = await Promise.all([tx.get(loanRef(tup.loanId)), tx.get(installmentsOf(tup.loanId))]);
    const loan = loanSnap.data();
    const now = new Date();
    const finish = (status, extra = {}) => {
      tx.update(tupRef, { status, decidedBy: adminId, decidedAt: now, decisionNote: b.note, ...extra });
      if (status === 'rejected') tx.delete(db().doc(`topup_locks/${tup.loanId}`));
      audit(tx, { type: `topup_${status}`, uid: adminId, meta: { loanId: tup.loanId, tupId } });
      notifyCustomer(tx, tup.uid, { type: 'topup_decision', requestId: tup.loanId, title: status === 'approved' ? 'Top-up approved' : 'Top-up not approved', body: status === 'approved' ? 'Your top-up was approved. The amount will be sent to your bank account.' : 'We could not approve your top-up request this time.' });
      return { tupId, status };
    };
    if (!b.approve) return finish('rejected');
    const insts = sorted(instSnap);
    const block = topUpBlock(loan, insts, policy);
    if (block) throw new AppError(409, block);
    const offer = topUpOffer(loan, insts, policy, tup.amountPaise);
    return { ...finish('approved', offer), ...offer };
  }, RETRIES);
}

const payoutSchema = z.object({ utr: z.string().trim().toUpperCase().pipe(z.string().regex(/^[A-Z0-9]{8,30}$/)), amountPaise: z.number().int().positive() }).strict();

async function disburseTopUp(adminId, tupId, raw) {
  idParam(tupId, 'tup');
  const b = payoutSchema.parse(raw);
  return db().runTransaction(async (tx) => {
    const tupRef = db().doc(`topup_requests/${tupId}`);
    const [tupSnap, utrSnap] = await Promise.all([tx.get(tupRef), tx.get(db().doc(`utr_index/${b.utr}`))]);
    if (!tupSnap.exists) throw new AppError(404, 'NOT_FOUND');
    const tup = tupSnap.data();
    if (tup.status !== 'approved') throw new AppError(409, 'TOPUP_NOT_APPROVED');
    if (config.payoutSeparation && tup.decidedBy === adminId) throw new AppError(403, 'SEPARATION_OF_DUTIES');
    if (b.amountPaise !== tup.netPaise) throw new AppError(422, 'AMOUNT_MISMATCH');
    if (utrSnap.exists) throw new AppError(409, 'UTR_ALREADY_USED');
    const [loanSnap, instSnap] = await Promise.all([tx.get(loanRef(tup.loanId)), tx.get(installmentsOf(tup.loanId))]);
    const loan = loanSnap.data();
    if (loan.status !== 'ACTIVE') throw new AppError(409, 'LOAN_NOT_ACTIVE');
    const insts = sorted(instSnap);
    const open = insts.filter((i) => owing(i) > 0);
    if (!open.length) throw new AppError(409, 'LOAN_NOT_ACTIVE');
    const now = new Date();
    const shares = splitEvenly(tup.amountPaise + tup.interestPaise, open.length);
    open.forEach((i, k) => {
      i.duePaise += shares[k]; i.topUpPaise = (i.topUpPaise || 0) + shares[k]; i.status = statusOf(i);
      tx.update(i.ref, { duePaise: i.duePaise, topUpPaise: i.topUpPaise, status: i.status });
    });
    tx.create(db().doc(`utr_index/${b.utr}`), { loanId: tup.loanId, at: now });
    tx.update(tupRef, { status: 'disbursed', disbursedBy: adminId, disbursedAt: now, utr: b.utr });
    tx.delete(db().doc(`topup_locks/${tup.loanId}`));
    bump(tx, loanRef(tup.loanId), loan, {
      summary: { ...loan.summary, ...summarize(insts, now) }, topUpPrincipalPaise: (loan.topUpPrincipalPaise || 0) + tup.amountPaise,
      topUpInterestPaise: (loan.topUpInterestPaise || 0) + tup.interestPaise, topUpCount: (loan.topUpCount || 0) + 1,
    }, { now });
    timeline(tx, tup.loanId, 'top_up', 'Top-up amount sent to your bank account', now);
    notifyCustomer(tx, tup.uid, { type: 'topup_disbursed', requestId: tup.loanId, title: 'Top-up sent', body: 'Your top-up amount has been sent to your bank account.' });
    audit(tx, { type: 'topup_disbursed', uid: adminId, meta: { loanId: tup.loanId, tupId, amountPaise: tup.amountPaise } });
    return { tupId, status: 'disbursed', outstandingPaise: summarize(insts, now).outstandingPaise };
  }, RETRIES);
}

async function listTopUps(query) {
  const q = z.object({ status: z.enum(['pending', 'approved', 'rejected', 'disbursed']).optional(), loanId: z.string().regex(ID('ln')).optional() }).strict().parse(query ?? {});
  let ref = db().collection('topup_requests');
  if (q.status) ref = ref.where('status', '==', q.status);
  if (q.loanId) ref = ref.where('loanId', '==', q.loanId);
  return { topUps: (await ref.orderBy('createdAt', 'desc').limit(100).get()).docs.map((d) => tupView(d.data())) };
}

module.exports = {
  quoteCoolingOff, coolingOffQuoteOwn, coolingOffOrderOwn, coolingOffQuoteAdmin, coolingOffManual,
  requestRestructure, decideRestructure, listRestructures,
  topUpBlock, topUpOffer, topUpOwn, requestTopUp, decideTopUp, disburseTopUp, listTopUps,
};
