// Repayment ledger. ONE function (applyInTx) records every payment — online, agent cash, admin-recorded — so the
// rules live in one place: oldest instalment first, partial payments allowed, overpayment refused, the loan closes the
// moment the last paisa is paid, and the same reference can never be recorded twice.
//   loan_payments/{pay_…}   = { paymentId, loanId, uid, amountPaise, channel, status: completed|reversed, allocations[], reference,
//                               receiptNo, recordedBy{role,uid}, agentId|null, createdAt, [reversedAt, reversedBy, reverseReason] }
//   payment_refs/{channel_hash}  one per channel+reference (replay guard; kept even after a reversal)
//   payment_orders/{ord_…}  = { orderId, kind: order|qr, loanId, uid, amountPaise, gatewayOrderId, gatewayQrId, qrImageUrl, closesAt,
//                               status: created|paid|needs_review|cancelled, gatewayPaymentId, utr, lastFailure, agentId|null, collectionId|null, expireAt }
//   payment_mismatches/{pay_…}   reconciliation found an online payment the gateway disagrees with
//   instalments carry carriedOutPaise / carriedInPaise when an agent moved an unpaid rest to the next instalment
//   webhook_events/{eventId} = { eventId, status: applied|needs_review, … }   exactly-once processing of gateway callbacks
const { z } = require('zod');
const { db, FieldValue } = require('../config/firebase');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { inDays } = require('../lib/ttl');
const { notifyAdmins, notifyCustomer, notifyAgent } = require('../lib/notify');
const { bump } = require('../lib/versioned');
const { allocate, carryForward } = require('../finance');
const { dto } = require('../security/dto');
const { fsm, terminalFields } = require('./loan.fsm');
const lending = require('./lending');
const { getGateway } = require('./gateway');
const config = require('../config');
const { newId, newReceiptNo, ID, loanRef, timeline, istDate, sha256 } = require('./common');
const { ownedLoan } = require('./application.service');
const documents = require('../documents/document.service');

// Payments on one loan can arrive together (webhook retries, an agent and the office at once): allow more retries than the default 5.
const RETRIES = { maxAttempts: 10 };
const installmentsOf = (loanId) => db().collection(`loan_schedules/${loanId}/installments`);
const paymentRef = (id) => db().doc(`loan_payments/${id}`);

const customerPayment = dto({ paymentId: true, amountPaise: true, channel: true, status: true, receiptNo: true, createdAt: true, allocations: [{ n: true, amountPaise: true }] });
const adminPayment = dto({
  paymentId: true, loanId: true, amountPaise: true, channel: true, status: true, receiptNo: true, reference: true, createdAt: true,
  allocations: [{ n: true, amountPaise: true }], recordedBy: { role: true, uid: true }, agentId: true, reversedAt: true, reverseReason: true,
});
const installmentView = dto({ n: true, dueDate: true, duePaise: true, paidPaise: true, status: true, carriedInPaise: true, carriedOutPaise: true });
const summaryView = dto({ outstandingPaise: true, paidPaise: true, nextDueDate: true, overdue: true, instalmentCount: true });

const referenceSchema = z.string().trim().regex(/^[A-Za-z0-9_-]{8,60}$/);
const amountSchema = z.number().int().min(1);

// Outstanding, paid and next due date, derived from the instalments themselves (never incremented by hand).
function summarize(insts, now) {
  const next = insts.find((i) => i.paidPaise < i.duePaise);
  return {
    outstandingPaise: insts.reduce((s, i) => s + i.duePaise - i.paidPaise, 0),
    paidPaise: insts.reduce((s, i) => s + i.paidPaise, 0),
    nextDueDate: next ? next.dueDate : null,
    overdue: next ? next.dueDate < istDate(now) : false,
    instalmentCount: insts.length,
  };
}
const statusOf = (i) => (i.paidPaise >= i.duePaise ? 'paid' : i.paidPaise > 0 ? 'partial' : 'due');

// Move the unpaid rest of the oldest open instalment to the next one (finance.carryForward), on the in-memory list and in
// the transaction. `coverPaise` = what this collection pays towards it now or has pledged (a pending online part).
function applyCarry(tx, insts, coverPaise) {
  let plan;
  try { plan = carryForward(insts, coverPaise); } catch (e) { throw new AppError(422, e.code || 'NOTHING_TO_CARRY'); }
  const from = insts.find((i) => i.n === plan.fromN);
  const to = insts.find((i) => i.n === plan.toN);
  from.duePaise -= plan.amountPaise;
  from.carriedOutPaise = (from.carriedOutPaise || 0) + plan.amountPaise;
  to.duePaise += plan.amountPaise;
  to.carriedInPaise = (to.carriedInPaise || 0) + plan.amountPaise;
  from.status = statusOf(from);
  tx.update(from.ref, { duePaise: from.duePaise, carriedOutPaise: from.carriedOutPaise, status: from.status });
  tx.update(to.ref, { duePaise: to.duePaise, carriedInPaise: to.carriedInPaise });
  return plan;
}

function carryNotice(tx, loan, plan, by, now) {
  timeline(tx, loan.loanId, 'carried_forward', 'Part of an instalment moved to the next one', now);
  notifyCustomer(tx, loan.uid, { type: 'instalment_carried_forward', requestId: loan.loanId, title: 'Instalment updated', body: 'Part of this instalment was moved to your next instalment.' });
  audit(tx, { type: 'instalment_carried_forward', uid: by.uid, meta: { loanId: loan.loanId, ...plan } });
}

// A collection with no cash part (online only) that carries the rest forward: just the carry, no payment yet.
async function carryOnlyInTx(tx, { loanId, coverPaise, recordedBy, authorize }) {
  const [loanSnap, instSnap] = await Promise.all([tx.get(loanRef(loanId)), tx.get(installmentsOf(loanId))]);
  if (!loanSnap.exists) throw new AppError(404, 'NOT_FOUND');
  const loan = loanSnap.data();
  if (authorize) authorize(loan);
  if (loan.status !== 'ACTIVE') throw new AppError(409, 'LOAN_NOT_ACTIVE');
  const insts = instSnap.docs.map((d) => ({ ref: d.ref, ...d.data() })).sort((a, b) => a.n - b.n);
  const now = new Date();
  const plan = applyCarry(tx, insts, coverPaise);
  const summary = summarize(insts, now);
  bump(tx, loanRef(loanId), loan, { summary }, { now });
  carryNotice(tx, loan, plan, recordedBy, now);
  return { carried: plan, summary };
}

// Puts back a carry-forward made for a collection whose online part was then cancelled (unpaid): the amount returns from
// instalment `toN` to `fromN`. Skipped (false) if `toN` has since been paid past what it owed before the carry.
async function undoCarryInTx(tx, { loanId, plan, by, now = new Date() }) {
  const [loanSnap, instSnap] = await Promise.all([tx.get(loanRef(loanId)), tx.get(installmentsOf(loanId))]);
  const loan = loanSnap.data();
  if (!loan || loan.status !== 'ACTIVE') return false;
  const insts = instSnap.docs.map((d) => ({ ref: d.ref, ...d.data() })).sort((a, b) => a.n - b.n);
  const from = insts.find((i) => i.n === plan.fromN);
  const to = insts.find((i) => i.n === plan.toN);
  if (!from || !to || to.duePaise - plan.amountPaise < to.paidPaise) return false;
  from.duePaise += plan.amountPaise;
  from.carriedOutPaise = Math.max(0, (from.carriedOutPaise || 0) - plan.amountPaise);
  to.duePaise -= plan.amountPaise;
  to.carriedInPaise = Math.max(0, (to.carriedInPaise || 0) - plan.amountPaise);
  from.status = statusOf(from);
  to.status = statusOf(to);
  tx.update(from.ref, { duePaise: from.duePaise, carriedOutPaise: from.carriedOutPaise, status: from.status });
  tx.update(to.ref, { duePaise: to.duePaise, carriedInPaise: to.carriedInPaise, status: to.status });
  bump(tx, loanRef(loanId), loan, { summary: summarize(insts, now) }, { now });
  timeline(tx, loanId, 'carry_reversed', 'An online payment was cancelled: the instalment is back to its full amount', now);
  audit(tx, { type: 'instalment_carry_reversed', uid: by.uid, meta: { loanId, ...plan } });
  return true;
}

// Everything that follows a loan reaching zero (call after all reads): ends the agent assignment, frees the customer's
// single-loan lock, writes the timeline and tells the customer, the office and the agent.
function closeEffects(tx, loan, lp, now, { how = 'Loan fully repaid' } = {}) {
  if (loan.assignmentId) tx.update(db().doc(`agent_assignments/${loan.assignmentId}`), { status: 'ended', endedAt: now, endedBy: 'system', endReason: 'Loan closed' });
  lending.release(tx, lp, { now });
  timeline(tx, loan.loanId, 'closed', how, now);
  notifyCustomer(tx, loan.uid, { type: 'loan_closed', requestId: loan.loanId, title: 'Loan closed', body: 'Your loan is now closed. Thank you!' });
  notifyAdmins(tx, { type: 'loan_closed', requestId: loan.loanId, title: 'Loan closed', body: 'A loan has been closed.' });
  if (loan.assignedAgentId) notifyAgent(tx, loan.assignedAgentId, { type: 'loan_closed', requestId: loan.loanId, title: 'Loan closed', body: 'A loan on your list has been closed.' });
}

// Record one payment inside the caller's transaction. All reads happen first, then all writes.
async function applyInTx(tx, p) {
  const { loanId, amountPaise, channel, reference, recordedBy, agentId = null, authorize, carryPledgedPaise = null, adjust = null, mustClose = false, closedAs = null } = p;
  const refKey = `${channel}_${sha256(reference).slice(0, 40)}`;
  const [loanSnap, instSnap, refSnap] = await Promise.all([tx.get(loanRef(loanId)), tx.get(installmentsOf(loanId)), tx.get(db().doc(`payment_refs/${refKey}`))]);
  if (!loanSnap.exists) throw new AppError(404, 'NOT_FOUND');
  const loan = loanSnap.data();
  if (authorize) authorize(loan);
  if (loan.status !== 'ACTIVE') throw new AppError(409, 'LOAN_NOT_ACTIVE');
  if (refSnap.exists) throw new AppError(409, 'DUPLICATE_PAYMENT');
  const lp = await lending.read(tx, loan.uid);

  const insts = instSnap.docs.map((d) => ({ ref: d.ref, ...d.data() })).sort((a, b) => a.n - b.n);
  if (adjust) adjust(tx, insts, loan); // e.g. a foreclosure rebate/fee, applied to the instalments before this payment is allocated
  let allocations;
  try { allocations = allocate(insts, amountPaise); } catch { throw new AppError(422, 'OVERPAYMENT'); }
  const now = new Date();
  // Carry first (it lowers the oldest instalment's amount), then allocate against the new amounts.
  const carried = carryPledgedPaise === null ? null : applyCarry(tx, insts, amountPaise + carryPledgedPaise);
  if (carried) allocations = allocate(insts, amountPaise);

  for (const a of allocations) {
    const inst = insts.find((i) => i.n === a.n);
    inst.paidPaise += a.amountPaise;
    inst.status = statusOf(inst);
    tx.update(inst.ref, { paidPaise: inst.paidPaise, status: inst.status });
  }
  const summary = summarize(insts, now);
  const closed = summary.outstandingPaise === 0;
  if (mustClose && !closed) throw new AppError(409, 'QUOTE_STALE');
  const paymentId = newId('pay');
  const receiptNo = newReceiptNo();
  // An EMI invoice for every payment; a No Objection Certificate for the one that clears the loan.
  const docs = documents.enqueue(tx, loan, [{ type: 'emi_invoice', paymentId, receiptNo }, ...(closed ? [{ type: 'noc' }] : [])], now);
  const patch = { summary, ...docs.patch, ...(closed ? { closureDocId: docs.ids[1] } : {}) };
  if (closed) Object.assign(patch, { status: fsm.assert(loan.status, 'close'), closedAt: now, ...(closedAs ? { closedAs } : {}), ...terminalFields(now) });
  bump(tx, loanRef(loanId), loan, patch, { now });

  tx.create(paymentRef(paymentId), {
    paymentId, loanId, uid: loan.uid, amountPaise, channel, status: 'completed', allocations, reference, receiptNo,
    recordedBy, agentId, createdAt: now, receiptDocId: docs.ids[0], ...(carried ? { carriedForward: carried } : {}),
  });
  tx.create(db().doc(`payment_refs/${refKey}`), { paymentId, at: now });
  if (channel === 'cash' && agentId) tx.update(db().doc(`agents/${agentId}`), { cashInHandPaise: FieldValue.increment(amountPaise) });

  if (carried) carryNotice(tx, loan, carried, recordedBy, now);
  if (closed) {
    closeEffects(tx, loan, lp, now);
  } else {
    timeline(tx, loanId, 'payment', 'Payment received', now);
  }
  notifyCustomer(tx, loan.uid, { type: 'payment_received', requestId: loanId, title: 'Payment received', body: 'We received your payment.' });
  // The assigned agent hears about payments they did not take themselves (online, at the office, another agent's order).
  if (loan.assignedAgentId && recordedBy.uid !== loan.assignedAgentId) {
    notifyAgent(tx, loan.assignedAgentId, { type: 'payment_received', requestId: loanId, title: 'Payment received', body: 'A customer on your list made a payment.' });
  }
  if (agentId) notifyAdmins(tx, { type: 'agent_collection', requestId: loanId, title: 'Collection recorded', body: 'An agent collected a payment.' });
  audit(tx, { type: 'payment_recorded', uid: recordedBy.uid, meta: { loanId, paymentId, channel, amountPaise, closed } });
  return { paymentId, receiptNo, summary, closed, uid: loan.uid, carried };
}

const manualSchema = z.object({ amountPaise: amountSchema, channel: z.enum(['bank_transfer', 'upi', 'cash_deposit']), reference: referenceSchema }).strict();

// Staff record a payment received outside the app (bank transfer, UPI, cash deposit). The bank reference is mandatory and unique.
async function recordManual(adminId, loanId, raw) {
  const b = manualSchema.parse(raw);
  const out = await db().runTransaction((tx) => applyInTx(tx, { loanId, amountPaise: b.amountPaise, channel: b.channel, reference: b.reference, recordedBy: { role: 'admin', uid: adminId } }), RETRIES);
  return { paymentId: out.paymentId, receiptNo: out.receiptNo, summary: summaryView(out.summary), closed: out.closed };
}

const reverseSchema = z.object({ reason: z.string().trim().min(5).max(300) }).strict();

async function reverse(adminId, paymentId, raw) {
  const b = reverseSchema.parse(raw);
  await db().runTransaction(async (tx) => {
    const paySnap = await tx.get(paymentRef(paymentId));
    if (!paySnap.exists) throw new AppError(404, 'NOT_FOUND');
    const pay = paySnap.data();
    const [loanSnap, instSnap] = await Promise.all([tx.get(loanRef(pay.loanId)), tx.get(installmentsOf(pay.loanId))]);
    const loan = loanSnap.data();
    if (pay.status !== 'completed') throw new AppError(409, 'ALREADY_REVERSED');
    if (loan.closedAs === 'written_off') throw new AppError(409, 'LOAN_WRITTEN_OFF');
    const lp = await lending.read(tx, loan.uid);
    // its receipt, and the closure certificate if undoing this payment reopens the loan
    const docsToRevoke = await documents.readForRevoke(tx, [pay.receiptDocId, loan.status === 'CLOSED' ? loan.closureDocId : null]);
    const now = new Date();

    const insts = instSnap.docs.map((d) => ({ ref: d.ref, ...d.data() })).sort((a, b2) => a.n - b2.n);
    for (const a of pay.allocations) {
      const inst = insts.find((i) => i.n === a.n);
      if (!inst || inst.paidPaise < a.amountPaise) throw new AppError(409, 'LEDGER_INCONSISTENT');
      inst.paidPaise -= a.amountPaise;
      inst.status = statusOf(inst);
      tx.update(inst.ref, { paidPaise: inst.paidPaise, status: inst.status });
    }
    const patch = { summary: summarize(insts, now) };
    if (loan.status === 'CLOSED') { // a payment on a closed loan is being undone: the loan reopens, if the customer has no other open loan
      if (lp.activeLoanId) throw new AppError(409, 'LOAN_REOPEN_BLOCKED');
      Object.assign(patch, { status: fsm.assert('CLOSED', 'reopen'), closedAt: FieldValue.delete(), piiPurgeAt: null, closureDocId: null });
      lending.lock(tx, lp, loan.loanId, now);
      if (loan.assignmentId) tx.update(db().doc(`agent_assignments/${loan.assignmentId}`), { status: 'active', endedAt: null, endedBy: null, endReason: null });
    } else if (loan.status !== 'ACTIVE') {
      throw new AppError(409, 'LOAN_NOT_ACTIVE');
    }
    bump(tx, loanRef(pay.loanId), loan, patch, { now });
    tx.update(paymentRef(paymentId), { status: 'reversed', reversedAt: now, reversedBy: adminId, reverseReason: b.reason });
    documents.revokeInTx(tx, docsToRevoke, { by: adminId, reason: `Payment reversed: ${b.reason}`, now });
    if (pay.channel === 'cash' && pay.agentId) tx.update(db().doc(`agents/${pay.agentId}`), { cashInHandPaise: FieldValue.increment(-pay.amountPaise) });
    timeline(tx, pay.loanId, 'payment_reversed', 'A payment was reversed', now);
    audit(tx, { type: 'payment_reversed', uid: adminId, meta: { loanId: pay.loanId, paymentId, amountPaise: pay.amountPaise } });
    notifyCustomer(tx, loan.uid, { type: 'payment_reversed', requestId: pay.loanId, title: 'Payment reversed', body: 'A payment on your loan was reversed. Open your loan for details.' });
  });
  return { ok: true };
}

// ── reads ──
async function scheduleOwn(uid, loanId) {
  const loan = await ownedLoan(uid, loanId);
  if (!loan.summary) return { summary: null, installments: [] };
  const snap = await installmentsOf(loanId).orderBy('n', 'asc').get();
  return { summary: summaryView(loan.summary), installments: snap.docs.map((d) => installmentView(d.data())) };
}

async function paymentsOwn(uid, loanId) {
  await ownedLoan(uid, loanId);
  const snap = await db().collection('loan_payments').where('loanId', '==', loanId).orderBy('createdAt', 'desc').limit(100).get();
  return { payments: snap.docs.map((d) => customerPayment(d.data())) };
}

async function paymentsAdmin(loanId) {
  const snap = await db().collection('loan_payments').where('loanId', '==', loanId).orderBy('createdAt', 'desc').limit(200).get();
  return { payments: snap.docs.map((d) => adminPayment(d.data())) };
}

// ── online payments ──
// payment_orders/{ord_…} also covers agent UPI QR codes: kind 'qr' with gatewayQrId instead of gatewayOrderId.
// A captured gateway payment reaches us by up to three routes — the webhook, the app's checkout callback (verify), and
// the reconciliation job — and all of them go through settle(): payment_refs (online_<gateway payment id>) and the
// order's status make it exactly-once whichever arrives first.
const orderSchema = z.object({ amountPaise: amountSchema.optional() }).strict();
const QR_TTL_MS = 2 * 3600e3;
const REUSE_MIN_LEFT_MS = 5 * 60e3; // an open order about to close is not handed out again
const toDate = (t) => (t?.toDate ? t.toDate() : t ?? null);
const iso = (t) => toDate(t)?.toISOString() ?? null;

// "Pay with UPI app" links for a QR, as the archived app had: the QR's own payment (merchant UPI ID, exact amount and the
// reference Razorpay puts in the QR), so paying through GPay/PhonePe/Paytm credits the QR exactly like scanning it.
// null when no payee is configured (only with live keys, see config): the app then shows the QR alone.
// ponytail: copies the payload inside Razorpay's QR (`tr` = QR id without `qr_` + `qrv2`, mode 22); if Razorpay changes
// it, switch to their S2S UPI intent API, which returns the link itself.
function upiLinks(qrId, amountPaise, payee = config.payments.upiPayee) {
  if (!payee || !qrId) return null;
  const pn = encodeURIComponent(payee.name);
  const q = `am=${(amountPaise / 100).toFixed(2)}&cu=INR&mc=7338&mode=22&pa=${payee.vpa}&pn=${pn}&tn=${encodeURIComponent(`Payment To ${payee.name}`)}&tr=${qrId.replace(/^qr_/, '')}qrv2`;
  return { any: `upi://pay?${q}`, gpay: `tez://upi/pay?${q}`, phonepe: `phonepe://pay?${q}`, paytm: `paytmmp://pay?${q}` };
}

// What the apps get for an order (the same on a repeat tap, which returns the open order).
function orderView(o) {
  const qr = { gatewayQrId: o.gatewayQrId, qrImageUrl: o.qrImageUrl, closesAt: iso(o.closesAt) };
  return o.kind === 'qr'
    ? { orderId: o.orderId, kind: 'qr', ...qr, amountPaise: o.amountPaise, currency: 'INR' }
    : { orderId: o.orderId, gatewayOrderId: o.gatewayOrderId, amountPaise: o.amountPaise, currency: 'INR', keyId: getGateway().publicKey, ...qr, upi: upiLinks(o.gatewayQrId, o.amountPaise), status: 'created' };
}

// A repeat tap (or a second phone) gets the open order back instead of a second QR that could also be paid.
// ponytail: two taps in the same instant can still each open one; the spare QR closes unpaid (or, if paid, is parked for refund).
async function reusableOrder(loan, amountPaise) {
  const snap = await db().collection('payment_orders').where('loanId', '==', loan.loanId).where('status', '==', 'created').get();
  const soon = Date.now() + REUSE_MIN_LEFT_MS;
  // Only an order made with the gateway account checkout uses now: one from another key (fake → test → live) can't be paid.
  const keyId = getGateway().publicKey ?? null;
  return snap.docs.map((d) => d.data()).find((o) => o.kind === 'order' && !o.agentId && !o.foreclosure && o.uid === loan.uid
    && o.amountPaise === amountPaise && (o.gatewayQrId || o.gatewayOrderId) && o.keyId === keyId && toDate(o.closesAt)?.getTime() > soon) ?? null;
}

// An order for an amount on an ACTIVE loan, always with a single-use fixed-amount UPI QR (customers pay by UPI in our own
// screen, never in a gateway checkout). Customers pay their own (createOrder, foreclosure, cooling-off); an agent opens one
// for the online part of a collection (kind 'qr': QR only, credited to that agent's collection).
async function openOrder(loan, amountPaise, { agentId = null, collectionId = null, qr = false, foreclosure = null } = {}) {
  if (loan.status !== 'ACTIVE') throw new AppError(409, 'LOAN_NOT_ACTIVE');
  if (!foreclosure && amountPaise > loan.summary.outstandingPaise) throw new AppError(422, 'OVERPAYMENT'); // a foreclosure quote fixes its own amount
  const open = !agentId && !foreclosure ? await reusableOrder(loan, amountPaise) : null;
  if (open) return orderView(open);
  const gw = getGateway();
  const orderId = newId('ord');
  const now = new Date();
  const closesAt = new Date(now.getTime() + QR_TTL_MS);
  // The QR first: an account that cannot make one leaves nothing half-created. A gateway account without the QR Codes
  // feature still takes payments through the gateway checkout, so an order (not an agent QR) opens without a QR then.
  // ponytail: every such order pays one refused QR call; cache "QR unsupported" per process if that latency matters.
  let q = null;
  try {
    q = await gw.createQr({ qrId: orderId, amountPaise, closeBy: closesAt });
  } catch (e) {
    if (qr || e.code !== 'PAYMENT_PROVIDER_ERROR') throw e; // an agent QR needs the QR; an outage is an outage
  }
  const g = qr ? null : await gw.createOrder({ orderId, amountPaise });
  const doc = {
    orderId, kind: qr ? 'qr' : 'order', loanId: loan.loanId, uid: loan.uid, amountPaise,
    gatewayOrderId: g?.id ?? null, gatewayQrId: q?.id ?? null, qrImageUrl: q?.imageUrl ?? null, closesAt, keyId: gw.publicKey ?? null,
    status: 'created', agentId, collectionId, foreclosure, createdAt: now, expireAt: inDays(7, now),
  };
  await db().doc(`payment_orders/${orderId}`).create(doc);
  return orderView(doc);
}

async function createOrder(uid, loanId, raw) {
  const b = orderSchema.parse(raw ?? {});
  const loan = await ownedLoan(uid, loanId);
  if (loan.status !== 'ACTIVE') throw new AppError(409, 'LOAN_NOT_ACTIVE');
  const insts = (await installmentsOf(loanId).orderBy('n', 'asc').get()).docs.map((d) => d.data());
  const nextDue = insts.find((i) => i.paidPaise < i.duePaise);
  if (!nextDue) throw new AppError(409, 'LOAN_NOT_ACTIVE');
  return openOrder(loan, b.amountPaise ?? (nextDue.duePaise - nextDue.paidPaise));
}

// Applies a foreclosure quote's rebate/fee to the instalments, only if the loan still owes exactly what it did at quote time.
const foreclosureAdjust = (fc) => (tx, insts) => {
  if (insts.reduce((s, i) => s + i.duePaise - i.paidPaise, 0) !== fc.outstandingPaise) throw new AppError(409, 'QUOTE_STALE');
  for (const a of fc.adjustments) {
    const inst = insts.find((i) => i.n === a.n);
    inst.duePaise += a.deltaPaise;
    tx.update(inst.ref, { duePaise: inst.duePaise, ...(a.deltaPaise < 0 ? { foreclosureRebatePaise: -a.deltaPaise } : { foreclosureFeePaise: a.deltaPaise }) });
  }
};

// Apply captured gateway payment p ({ id, amount }) to the order. Reads first (order, then applyInTx's), then writes.
async function settleInTx(tx, orderRef, p) {
  const order = (await tx.get(orderRef)).data();
  if (!order) throw new AppError(404, 'UNKNOWN_ORDER');
  if (order.status === 'paid') {
    if (order.gatewayPaymentId === p.id) return { paymentId: order.paymentId, already: true };
    throw new AppError(409, 'ORDER_ALREADY_PAID'); // a second capture on one order: refund it
  }
  if (p.amount !== order.amountPaise) throw new AppError(422, 'AMOUNT_MISMATCH');
  const out = await applyInTx(tx, {
    loanId: order.loanId, amountPaise: order.amountPaise, channel: 'online', reference: p.id,
    recordedBy: { role: 'gateway', uid: 'razorpay' }, agentId: order.agentId ?? null,
    ...(order.foreclosure ? { adjust: foreclosureAdjust(order.foreclosure), mustClose: true, closedAs: order.foreclosure.closedAs ?? null } : {}),
    authorize: (loan) => { if (loan.uid !== order.uid) throw new AppError(404, 'NOT_FOUND'); },
  });
  const now = new Date();
  tx.update(orderRef, { status: 'paid', paymentId: out.paymentId, gatewayPaymentId: p.id, utr: p.acquirer_data?.upi_transaction_id ?? null, paidAt: now });
  if (order.collectionId) tx.update(db().doc(`agent_collections/${order.collectionId}`), { status: 'completed', onlinePaymentId: out.paymentId, completedAt: now });
  return { paymentId: out.paymentId, applied: true };
}

// Park a payment that cannot be applied (wrong amount, loan already repaid, unknown order…): staff decide (refund).
// One review record per key; the order is marked needs_review (and kept) so other routes do not alert again.
async function recordReview(key, reason, p, orderRef = null) {
  await db().runTransaction(async (tx) => {
    const ref = db().doc(`webhook_events/${key}`);
    const [ev, ord] = await Promise.all([tx.get(ref), orderRef ? tx.get(orderRef) : null]);
    if (ev.exists) return;
    const now = new Date();
    tx.create(ref, {
      eventId: key, status: 'needs_review', reason, gatewayPaymentId: p.id ?? null, gatewayOrderId: p.order_id ?? null, gatewayQrId: p.qr_code_id ?? null,
      amountPaise: p.amount ?? null, createdAt: now, expireAt: inDays(90, now),
    });
    if (ord?.exists && ord.data().status === 'needs_review') return; // already with staff
    if (ord?.exists && ord.data().status === 'created') tx.update(orderRef, { status: 'needs_review', reviewReason: reason, expireAt: null });
    audit(tx, { type: 'payment_needs_review', uid: 'gateway', meta: { eventId: key, reason, amountPaise: p.amount ?? null } });
    notifyAdmins(tx, { type: 'payment_needs_review', requestId: key, title: 'Payment needs review', body: 'A gateway payment could not be applied to a loan. It may need a refund.' });
  });
}

// Settle, exactly once per `eventId` when given (webhooks). Business-rule failures are parked, never dropped;
// infrastructure errors propagate (the gateway or the job retries).
async function settle(orderRef, p, eventId = null) {
  try {
    return await db().runTransaction(async (tx) => {
      const evRef = eventId ? db().doc(`webhook_events/${eventId}`) : null;
      if (evRef && (await tx.get(evRef)).exists) return { duplicate: true };
      const out = await settleInTx(tx, orderRef, p);
      const now = new Date();
      if (evRef) tx.create(evRef, { eventId, status: 'applied', paymentId: out.paymentId, createdAt: now, expireAt: inDays(90, now) });
      return out;
    }, RETRIES);
  } catch (e) {
    if (!(e instanceof AppError) || e.status >= 500) throw e;
    await recordReview(eventId ?? `pay_${p.id}`, e.code, p, orderRef);
    return { parked: true, reason: e.code };
  }
}

const findOrder = async (field, value) => (await db().collection('payment_orders').where(field, '==', value).limit(1).get()).docs[0]?.ref ?? null;

const EVENT_ID = /^[A-Za-z0-9_-]{6,100}$/;
const GW_ID = z.string().min(4).max(60);
const eventSchema = z.object({
  event: z.string(),
  created_at: z.number().int().optional(),
  payload: z.object({
    payment: z.object({ entity: z.object({
      id: GW_ID, order_id: GW_ID.nullish(), amount: z.number().int().positive(), status: z.string(),
      acquirer_data: z.object({ upi_transaction_id: z.string().max(64).nullish() }).nullish(), // the UTR shown on the receipt
    }) }),
    qr_code: z.object({ entity: z.object({ id: GW_ID }) }).optional(),
  }),
});
// Razorpay retries a webhook for 24 hours. A signed event much older than that (or from the future) is a replay: park it.
const REPLAY_WINDOW_SEC = 3 * 24 * 3600;

// Gateway callback. Verified (HMAC over the raw body) before anything else; processed exactly once per event id.
//   payment.captured   checkout orders. A capture without order_id is a QR payment: it arrives as qr_code.credited.
//   qr_code.credited   an agent's UPI QR was paid.
// Answered 200 once recorded (applied or parked) so the gateway stops retrying.
async function handleWebhook(raw, headers) {
  const event = getGateway().parseWebhook(raw, headers['x-razorpay-signature']);
  const eventId = headers['x-razorpay-event-id'];
  if (typeof eventId !== 'string' || !EVENT_ID.test(eventId)) throw new AppError(400, 'INVALID_EVENT_ID');
  const kind = event?.event;
  if (kind !== 'payment.captured' && kind !== 'qr_code.credited') return { ok: true, ignored: true };
  const parsed = eventSchema.safeParse(event);
  if (!parsed.success || parsed.data.payload.payment.entity.status !== 'captured') throw new AppError(400, 'INVALID_PAYLOAD');
  const p = parsed.data.payload.payment.entity;
  const qrId = parsed.data.payload.qr_code?.entity.id;
  if (kind === 'payment.captured' && !p.order_id) return { ok: true, ignored: true };
  if (kind === 'qr_code.credited' && !qrId) throw new AppError(400, 'INVALID_PAYLOAD');
  const forReview = { ...p, qr_code_id: qrId ?? null };

  const createdAt = parsed.data.created_at;
  const age = Date.now() / 1000 - (createdAt ?? 0);
  if (createdAt === undefined || age > REPLAY_WINDOW_SEC || age < -300) {
    await recordReview(eventId, 'STALE_EVENT', forReview);
    return { ok: true, parked: true };
  }
  const orderRef = kind === 'qr_code.credited' ? await findOrder('gatewayQrId', qrId) : await findOrder('gatewayOrderId', p.order_id);
  if (!orderRef) {
    await recordReview(eventId, 'UNKNOWN_ORDER', forReview);
    return { ok: true, parked: true };
  }
  const out = await settle(orderRef, p, eventId);
  // `already`: the same gateway payment came in under another event id (or via verify/reconciliation first).
  return { ok: true, ...(out.duplicate || out.already ? { duplicate: true } : out.parked ? { parked: true } : { applied: true }) };
}

const verifySchema = z.object({ orderId: z.string().regex(ID('ord')), razorpayPaymentId: GW_ID, razorpaySignature: z.string().regex(/^[a-f0-9]{64}$/) }).strict();

// Checkout's success callback, sent by the app: a fallback for a late or lost webhook, so the customer sees the payment
// at once. The checkout signature proves the pair came from the gateway; amount and status come from the gateway's own
// API, never from the app.
async function verifyPayment(uid, loanId, raw) {
  const b = verifySchema.parse(raw ?? {});
  const ref = db().doc(`payment_orders/${b.orderId}`);
  const order = (await ref.get()).data();
  if (!order || order.uid !== uid || order.loanId !== loanId || order.kind === 'qr') throw new AppError(404, 'NOT_FOUND');
  const gw = getGateway();
  if (!gw.checkoutSignatureValid(order.gatewayOrderId, b.razorpayPaymentId, b.razorpaySignature)) throw new AppError(400, 'INVALID_SIGNATURE');
  if (order.status !== 'paid') {
    const p = await gw.fetchPayment(b.razorpayPaymentId);
    if (!p || p.order_id !== order.gatewayOrderId) throw new AppError(422, 'PAYMENT_NOT_FOUND');
    if (p.status !== 'captured') return { status: 'processing', orderId: b.orderId }; // authorised, not captured yet: the webhook finishes it
    const out = await settle(ref, p);
    if (out.parked) throw new AppError(409, 'PAYMENT_NEEDS_REVIEW', 'payment needs review', { reason: out.reason });
  }
  const [o, loan] = await Promise.all([ref.get(), loanRef(loanId).get()]);
  return { status: 'paid', orderId: b.orderId, paymentId: o.data().paymentId, summary: summaryView(loan.data().summary) };
}

// Ask the gateway directly whether ONE open order was paid, and apply it if so. This is the "Check payment" button's
// source of truth: it needs no webhook (so it works behind a laptop, or when a webhook is late) and is safe to call any
// number of times — settlement is exactly-once per gateway payment. Returns the order's status afterwards.
async function syncOrder(orderId) {
  const ref = db().doc(`payment_orders/${orderId}`);
  const order = (await ref.get()).data();
  if (!order) throw new AppError(404, 'NOT_FOUND');
  if (order.status !== 'created') return order.status;
  const pays = await gatewayPayments(order);
  const p = pays.find((x) => x.status === 'captured');
  if (!p) {
    // A failed try does not end the order (the customer may pay again); its reason is shown to them.
    const failed = pays.filter((x) => x.status === 'failed').sort((a, b) => (b.created_at || 0) - (a.created_at || 0))[0];
    if (failed && failed.id !== order.lastFailure?.paymentId) {
      await ref.update({ lastFailure: { paymentId: failed.id, reason: String(failed.error_description || 'The payment did not go through.').slice(0, 200), at: new Date() } });
    }
    return 'created';
  }
  await settle(ref, p);
  return (await ref.get()).data().status;
}

// Every payment the gateway holds for an order: on the gateway order and on its QR.
async function gatewayPayments(o) {
  const gw = getGateway();
  const [onOrder, onQr] = await Promise.all([
    o.gatewayOrderId ? gw.fetchOrderPayments(o.gatewayOrderId) : [],
    o.gatewayQrId ? gw.fetchQrPayments(o.gatewayQrId) : [],
  ]);
  return [...onOrder, ...onQr.map((p) => ({ ...p, qr_code_id: o.gatewayQrId }))];
}

// Where one of the customer's orders stands. The Pay sheet polls this every few seconds: it asks the gateway directly
// (no webhook needed) and is safe to call any number of times.
async function orderStatusOwn(uid, loanId, orderId) {
  const ref = db().doc(`payment_orders/${orderId}`);
  const o = (await ref.get()).data();
  if (!o || o.uid !== uid || o.loanId !== loanId || o.agentId) throw new AppError(404, 'NOT_FOUND');
  if (o.status === 'created') {
    try { await syncOrder(orderId); } catch (e) { if (!(e instanceof AppError) || e.status < 500) throw e; /* gateway unreachable: last known state */ }
  }
  return statusView((await ref.get()).data());
}

// created | paid | expired (QR closed unpaid) | cancelled | needs_review (money received, staff must apply or refund it)
async function statusView(o) {
  const expired = o.status === 'created' && toDate(o.closesAt) && toDate(o.closesAt) <= new Date();
  const out = {
    orderId: o.orderId, status: expired ? 'expired' : o.status, amountPaise: o.amountPaise, closesAt: iso(o.closesAt),
    failureReason: o.status === 'created' ? (o.lastFailure?.reason ?? null) : null,
  };
  if (o.status !== 'paid') return out;
  const [pay, loan] = await Promise.all([paymentRef(o.paymentId).get(), loanRef(o.loanId).get()]);
  return { ...out, paymentId: o.paymentId, receiptNo: pay.data()?.receiptNo ?? null, gatewayPaymentId: o.gatewayPaymentId, utr: o.utr ?? null, paidAt: iso(o.paidAt), summary: summaryView(loan.data().summary) };
}

// Stops an open order: its QR is closed at the gateway so it can no longer be paid. Paid already → 409. A payment made
// just before the close still arrives (webhook / reconciliation) and is applied, or parked for staff: money is never dropped.
async function cancelOrder(orderId) {
  const ref = db().doc(`payment_orders/${orderId}`);
  const state = await syncOrder(orderId); // the customer may have paid a moment ago
  if (state === 'paid') throw new AppError(409, 'ALREADY_PAID');
  if (state !== 'created') return state;
  const o = (await ref.get()).data();
  // Closed on our side whatever the gateway answers; a late payment on it is still applied.
  if (o.gatewayQrId) await getGateway().closeQr(o.gatewayQrId).catch(() => {});
  await db().runTransaction(async (tx) => {
    const cur = (await tx.get(ref)).data();
    if (cur.status === 'created') tx.update(ref, { status: 'cancelled', cancelledAt: new Date() });
  });
  return (await ref.get()).data().status;
}

async function cancelOrderOwn(uid, loanId, orderId) {
  const ref = db().doc(`payment_orders/${orderId}`);
  const o = (await ref.get()).data();
  if (!o || o.uid !== uid || o.loanId !== loanId || o.agentId) throw new AppError(404, 'NOT_FOUND');
  await cancelOrder(orderId);
  return statusView((await ref.get()).data());
}

// Daily (safe to run any time): 1) open orders whose payment the gateway captured (a missed webhook) are settled;
// 2) recent online payments are checked against the gateway (refunded, missing, other amount) and each mismatch is
// sent to the admins once. Returns how many payments it settled.
const RECON_LOOKBACK_MS = 3 * 24 * 3600e3;
const WEBHOOK_GRACE_MS = 10 * 60e3;
async function reconcilePayments(now = new Date()) {
  const gw = getGateway();
  const since = new Date(now.getTime() - RECON_LOOKBACK_MS);
  const open = await db().collection('payment_orders').where('status', 'in', ['created', 'cancelled']).where('createdAt', '>=', since).limit(300).get();
  let settled = 0;
  for (const d of open.docs) {
    const o = d.data();
    if (now.getTime() - o.createdAt.toMillis() < WEBHOOK_GRACE_MS) continue; // the webhook is probably on its way
    const p = (await gatewayPayments(o)).find((x) => x.status === 'captured');
    if (p && (await settle(d.ref, p)).applied) settled += 1;
  }
  const recent = await db().collection('loan_payments').where('channel', '==', 'online').where('createdAt', '>=', since).limit(500).get();
  for (const d of recent.docs) {
    const pay = d.data();
    if (pay.status !== 'completed') continue;
    const g = await gw.fetchPayment(pay.reference);
    const reason = !g ? 'missing_at_gateway' : g.status !== 'captured' ? `gateway_${g.status}` : g.amount !== pay.amountPaise ? 'amount_differs' : null;
    if (reason) await flagMismatch(pay, reason, now);
  }
  return settled;
}

async function flagMismatch(pay, reason, now) {
  await db().runTransaction(async (tx) => {
    const ref = db().doc(`payment_mismatches/${pay.paymentId}`);
    if ((await tx.get(ref)).exists) return; // alerted already
    tx.create(ref, { paymentId: pay.paymentId, loanId: pay.loanId, gatewayPaymentId: pay.reference, amountPaise: pay.amountPaise, reason, status: 'open', createdAt: now });
    audit(tx, { type: 'payment_mismatch', uid: 'reconciliation', meta: { paymentId: pay.paymentId, loanId: pay.loanId, reason } });
    notifyAdmins(tx, { type: 'payment_mismatch', requestId: pay.loanId, title: 'Payment mismatch', body: 'An online payment does not match the payment gateway. Check it before anything else.' });
  });
}

module.exports = {
  RETRIES, applyInTx, foreclosureAdjust, closeEffects, statusOf, carryOnlyInTx, undoCarryInTx, openOrder, installmentsOf, recordManual, reverse, scheduleOwn, paymentsOwn, paymentsAdmin, createOrder,
  handleWebhook, verifyPayment, syncOrder, orderStatusOwn, cancelOrder, cancelOrderOwn, upiLinks, reconcilePayments, summarize, summaryView, installmentView, referenceSchema, amountSchema,
};
