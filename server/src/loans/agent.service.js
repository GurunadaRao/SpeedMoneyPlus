// Field agents (Phase 3 M2, decision Q-1): an agent works ONLY the ACTIVE loans currently assigned to them. Anything
// else answers 404, the same as a loan that does not exist.
//   portfolio      their loans (masked phones)
//   loan detail    borrower name, phone and address, nominee and referrer phones (decrypted, audited as agent_contacts_viewed), the
//                  loan terms, schedule and payments. Never documents, KYC numbers or bank details.
//   collections    cash, online (a single-use UPI QR on the agent's phone that the customer scans), or both at once; a
//                  partial amount may carry the unpaid rest of the instalment forward to the next one. An open QR can be
//                  cancelled, and loan detail returns it again (openCollection) after the app restarts.
//   handovers      cash collected → office (admin confirms receipt).
//   agents/{id}.cashInHandPaise  cash collected and not yet handed over (increment on collection, decrement on handover)
//   cash_handovers/{hov_…} = { handoverId, agentId, amountPaise, note, status: submitted|received, createdAt, receivedBy, receivedAt }
//   agent_collections/{col_…} = { collectionId, agentId, loanId, cashPaise, onlinePaise, cashPaymentId, receiptNo, orderId,
//                                 closesAt, carriedForward, status: completed|awaiting_online|cancelled, requestHash, createdAt }
//     The id is derived from (agent, Idempotency-Key): a retry finds the same collection and never records cash twice.
const { z } = require('zod');
const { db, FieldValue } = require('../config/firebase');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const idempotency = require('../lib/idempotency');
const { dto } = require('../security/dto');
const { maskPhone } = require('../security/mask');
const { newId, ID, loanRef, sha256 } = require('./common');
const { getGateway } = require('./gateway');
const payments = require('./payments.service');
const referrals = require('./referral.service');
const { nomineePhone } = require('./schemas');

const { applyInTx, carryOnlyInTx, openOrder, amountSchema, RETRIES, summaryView, installmentView, installmentsOf } = payments;
const loanId = z.string().regex(ID('ln'));
const cashSchema = z.object({ loanId, amountPaise: amountSchema }).strict();
const paise = z.number().int().min(0);
// onlineMode: 'upi_qr' = a single-use QR for the exact amount the customer scans (the app); 'checkout' = Razorpay checkout (older builds).
const collectSchema = z.object({
  loanId, cashPaise: paise.default(0), onlinePaise: paise.default(0), carryForward: z.boolean().default(false),
  onlineMode: z.enum(['checkout', 'upi_qr']).default('checkout'),
}).strict()
  .refine((b) => b.cashPaise + b.onlinePaise > 0, { message: 'collect a cash amount, an online amount, or both', path: ['cashPaise'] });
const handoverSchema = z.object({ amountPaise: amountSchema, note: z.string().trim().max(200).optional() }).strict();

const handoverView = dto({ handoverId: true, agentId: true, amountPaise: true, note: true, status: true, createdAt: true, receivedAt: true });
const paymentView = dto({ paymentId: true, amountPaise: true, channel: true, status: true, receiptNo: true, createdAt: true, allocations: [{ n: true, amountPaise: true }], agentId: true });
const agentRef = (id) => db().doc(`agents/${id}`);
const fullName = (u) => `${u.firstName || ''} ${u.lastName || ''}`.trim();
const addressView = (a) => (a?.line1 ? { line1: a.line1, line2: a.line2 || null, city: a.city || null, state: a.state || null, pincode: a.pincode || null } : null);

// Throws 404 unless the loan is in this agent's list. Used inside transactions (authorize) and for reads.
const ownLoanGuard = (agentUid) => (loan) => { if (loan.assignedAgentId !== agentUid || loan.deletedAt) throw new AppError(404, 'NOT_FOUND'); };

async function portfolio(agentUid) {
  const snap = await db().collection('loans').where('assignedAgentId', '==', agentUid).where('status', '==', 'ACTIVE').limit(100).get();
  const loans = snap.docs.map((d) => d.data());
  const users = loans.length ? await db().getAll(...loans.map((l) => db().doc(`users/${l.uid}`))) : [];
  const agent = (await agentRef(agentUid).get()).data() || {};
  return {
    cashInHandPaise: agent.cashInHandPaise || 0,
    loans: loans.map((l, i) => {
      const u = users[i].data() || {};
      return {
        loanId: l.loanId, borrowerName: fullName(u), phoneMasked: maskPhone(u.phone || ''),
        outstandingPaise: l.summary.outstandingPaise, nextDueDate: l.summary.nextDueDate, overdue: l.summary.overdue,
      };
    }),
  };
}

// Everything an agent needs to reach the customer and collect: full phone numbers (call / WhatsApp), terms, schedule,
// payments. The audit record is written before any number is returned.
async function loanDetail(agentUid, id) {
  const snap = await loanRef(id).get();
  if (!snap.exists) throw new AppError(404, 'NOT_FOUND');
  const loan = snap.data();
  ownLoanGuard(agentUid)(loan);
  if (loan.status !== 'ACTIVE') throw new AppError(404, 'NOT_FOUND');
  const [user, referral, insts, pays, open] = await Promise.all([
    db().doc(`users/${loan.uid}`).get(),
    loan.referral?.referralId ? referrals.col().doc(loan.referral.referralId).get() : null,
    installmentsOf(id).orderBy('n', 'asc').get(),
    db().collection('loan_payments').where('loanId', '==', id).orderBy('createdAt', 'desc').limit(100).get(),
    db().collection('agent_collections').where('loanId', '==', id).where('agentId', '==', agentUid).where('status', '==', 'awaiting_online').limit(1).get(),
  ]);
  const u = user.data() || {};
  const r = referral?.data() ?? null;
  await db().collection('audit_events').add({
    type: 'agent_contacts_viewed', uid: agentUid, at: new Date(),
    meta: { loanId: id, fields: ['borrowerPhone', ...(u.address?.line1 ? ['borrowerAddress'] : []), ...(loan.nominee?.phoneToken ? ['nomineePhone'] : []), ...(r?.phoneToken ? ['referralPhone'] : [])] },
  });
  return {
    loanId: id, status: loan.status,
    product: { title: loan.product?.title ?? null },
    terms: { principalPaise: loan.terms.principalPaise, tenureMonths: loan.terms.tenureMonths, frequency: loan.terms.frequency },
    disbursedAt: loan.disbursement?.disbursedAt?.toDate?.().toISOString() ?? null,
    summary: summaryView(loan.summary),
    // Basic contact info for visits and calls: name, phone, home address. Never KYC numbers, documents or bank details.
    borrower: { name: fullName(u), phone: u.phone ?? null, address: addressView(u.address) },
    nominee: loan.nominee ? { name: loan.nominee.name, relationship: loan.nominee.relationship, phone: loan.nominee.phoneToken ? nomineePhone(id, loan.nominee) : null } : null,
    referral: r ? { phone: referrals.referralPhone(r) } : null,
    installments: insts.docs.map((d) => installmentView(d.data())),
    payments: pays.docs.map((d) => paymentView(d.data())),
    openCollection: open.empty ? null : collectionView(open.docs[0].data()), // a QR still waiting to be paid, shown again
  };
}

// Cash received from a customer. The idempotency key doubles as the receipt reference, so a retry can never double-count.
async function recordCash(agentUid, raw, idemKey) {
  const b = cashSchema.parse(raw);
  return db().runTransaction(async (tx) => {
    const idem = await idempotency.begin(tx, agentUid, idemKey, raw);
    if (idem.replay !== undefined) return idem.replay;
    const out = await applyInTx(tx, {
      loanId: b.loanId, amountPaise: b.amountPaise, channel: 'cash', reference: `agent:${agentUid}:${idemKey}`,
      recordedBy: { role: 'agent', uid: agentUid }, agentId: agentUid, authorize: ownLoanGuard(agentUid),
    });
    const response = { paymentId: out.paymentId, receiptNo: out.receiptNo, amountPaise: b.amountPaise, outstandingPaise: out.summary.outstandingPaise, closed: out.closed };
    idempotency.finish(tx, idem, agentUid, response);
    return response;
  }, RETRIES);
}

const collectionRef = (agentUid, key) => db().doc(`agent_collections/col_${sha256(`${agentUid}\n${key}`).slice(0, 24)}`);
const collectionView = (c) => ({
  collectionId: c.collectionId, loanId: c.loanId, status: c.status, cashPaise: c.cashPaise, onlinePaise: c.onlinePaise,
  cash: c.cashPaymentId ? { paymentId: c.cashPaymentId, receiptNo: c.receiptNo } : null,
  online: !c.orderId ? null : c.onlineMode === 'upi_qr'
    ? { mode: 'upi_qr', orderId: c.orderId, gatewayQrId: c.gatewayQrId, qrImageUrl: c.qrImageUrl, amountPaise: c.onlinePaise, currency: 'INR', closesAt: c.closesAt ?? null }
    : { mode: 'checkout', orderId: c.orderId, gatewayOrderId: c.gatewayOrderId, amountPaise: c.onlinePaise, currency: 'INR', keyId: getGateway().publicKey },
  carriedForward: c.carriedForward ?? null, outstandingPaise: c.outstandingPaise,
});

// One visit, one collection: cash now, an online part paid on the agent's phone, or both. Step 1 (one transaction)
// records the cash and any carry-forward; step 2 opens the gateway order for the online part. A retry with the same
// Idempotency-Key skips step 1 and only finishes step 2 if it had not happened.
async function collect(agentUid, raw, idemKey) {
  const b = collectSchema.parse(raw);
  const ref = collectionRef(agentUid, idemKey);
  const requestHash = idempotency.hashBody(raw);
  const guard = ownLoanGuard(agentUid);
  const authorize = (loan) => {
    guard(loan);
    if (loan.status === 'ACTIVE' && b.cashPaise + b.onlinePaise > loan.summary.outstandingPaise) throw new AppError(422, 'OVERPAYMENT');
  };

  const col = await db().runTransaction(async (tx) => {
    const existing = await tx.get(ref);
    if (existing.exists) {
      if (existing.data().requestHash !== requestHash) throw new AppError(422, 'IDEMPOTENCY_KEY_REUSED');
      return existing.data();
    }
    const by = { role: 'agent', uid: agentUid };
    let out;
    if (b.cashPaise > 0) {
      out = await applyInTx(tx, {
        loanId: b.loanId, amountPaise: b.cashPaise, channel: 'cash', reference: `agent:${agentUid}:${idemKey}`,
        recordedBy: by, agentId: agentUid, authorize,
        carryPledgedPaise: b.carryForward ? b.onlinePaise : null, // the pending online part counts towards the instalment
      });
    } else if (b.carryForward) {
      out = await carryOnlyInTx(tx, { loanId: b.loanId, coverPaise: b.onlinePaise, recordedBy: by, authorize });
    } else {
      const loanSnap = await tx.get(loanRef(b.loanId)); // online only: check scope and amount now, the order comes after
      if (!loanSnap.exists) throw new AppError(404, 'NOT_FOUND');
      authorize(loanSnap.data());
      if (loanSnap.data().status !== 'ACTIVE') throw new AppError(409, 'LOAN_NOT_ACTIVE');
      out = { summary: loanSnap.data().summary };
    }
    const doc = {
      collectionId: ref.id, agentId: agentUid, loanId: b.loanId, cashPaise: b.cashPaise, onlinePaise: b.onlinePaise,
      cashPaymentId: out.paymentId ?? null, receiptNo: out.receiptNo ?? null, orderId: null, gatewayOrderId: null, onlineMode: b.onlineMode,
      carriedForward: out.carried ?? null, outstandingPaise: out.summary.outstandingPaise,
      status: b.onlinePaise > 0 ? 'awaiting_online' : 'completed', requestHash, createdAt: new Date(),
    };
    tx.create(ref, doc);
    audit(tx, { type: 'agent_collection', uid: agentUid, meta: { loanId: b.loanId, collectionId: ref.id, cashPaise: b.cashPaise, onlinePaise: b.onlinePaise, carryForward: b.carryForward } });
    return doc;
  }, RETRIES);

  if (col.onlinePaise > 0 && !col.orderId && col.status === 'awaiting_online') {
    // ponytail: two simultaneous retries can each open an order; the spare one is never paid and expires (payment_orders TTL).
    const loan = (await loanRef(col.loanId).get()).data();
    const order = await openOrder(loan, col.onlinePaise, { agentId: agentUid, collectionId: col.collectionId, qr: col.onlineMode === 'upi_qr' });
    const link = { orderId: order.orderId, gatewayOrderId: order.gatewayOrderId ?? null, gatewayQrId: order.gatewayQrId ?? null, qrImageUrl: order.qrImageUrl ?? null, closesAt: order.closesAt ?? null };
    await ref.update(link);
    return collectionView({ ...col, ...link });
  }
  return collectionView(col);
}

// The agent's app polls this while the customer pays (status turns `completed` when the gateway confirms).
async function getCollection(agentUid, collectionId) {
  let c = (await db().doc(`agent_collections/${collectionId}`).get()).data();
  if (!c || c.agentId !== agentUid) throw new AppError(404, 'NOT_FOUND');
  if (c.status === 'awaiting_online' && c.orderId) {
    // "Check payment": ask the gateway whether the customer paid (no webhook needed), then show the updated collection.
    try { await payments.syncOrder(c.orderId); } catch (e) { if (!(e instanceof AppError) || e.status < 500) throw e; /* gateway unreachable: show the last known state */ }
    c = (await db().doc(`agent_collections/${collectionId}`).get()).data();
  }
  return collectionView(c);
}
// The customer will not pay the online part: close its QR. Refused once paid (the customer may have paid a moment ago:
// cancelOrder asks the gateway first). Cash already recorded stays recorded; the online amount simply stays owed, and a
// carry-forward that counted on it is put back (the instalment returns to its full amount).
async function cancelCollection(agentUid, collectionId) {
  const ref = db().doc(`agent_collections/${collectionId}`);
  const c = (await ref.get()).data();
  if (!c || c.agentId !== agentUid) throw new AppError(404, 'NOT_FOUND');
  if (c.status === 'completed') throw new AppError(409, 'ALREADY_PAID');
  if (c.status !== 'awaiting_online') return collectionView(c);
  if (c.orderId) await payments.cancelOrder(c.orderId);
  await db().runTransaction(async (tx) => {
    const cur = (await tx.get(ref)).data();
    if (cur.status !== 'awaiting_online') return;
    const carryReversed = cur.carriedForward
      ? await payments.undoCarryInTx(tx, { loanId: c.loanId, plan: cur.carriedForward, by: { role: 'agent', uid: agentUid } })
      : false;
    tx.update(ref, { status: 'cancelled', cancelledAt: new Date(), carryReversed });
    audit(tx, { type: 'agent_collection_cancelled', uid: agentUid, meta: { loanId: c.loanId, collectionId, onlinePaise: c.onlinePaise, carryReversed } });
  });
  return collectionView((await ref.get()).data());
}

const collectionIdParam = (v) => {
  if (typeof v !== 'string' || !/^col_[a-f0-9]{24}$/.test(v)) throw new AppError(404, 'NOT_FOUND');
  return v;
};

async function submitHandover(agentUid, raw) {
  const b = handoverSchema.parse(raw);
  const [agent, pending] = await Promise.all([
    agentRef(agentUid).get(),
    db().collection('cash_handovers').where('agentId', '==', agentUid).where('status', '==', 'submitted').get(),
  ]);
  const free = (agent.data()?.cashInHandPaise || 0) - pending.docs.reduce((s, d) => s + d.data().amountPaise, 0);
  if (b.amountPaise > free) throw new AppError(422, 'EXCEEDS_CASH_IN_HAND');
  const handoverId = newId('hov');
  const now = new Date();
  const doc = { handoverId, agentId: agentUid, amountPaise: b.amountPaise, note: b.note ?? null, status: 'submitted', createdAt: now };
  await db().doc(`cash_handovers/${handoverId}`).create(doc);
  return handoverView(doc);
}

async function confirmHandover(adminId, handoverId) {
  return db().runTransaction(async (tx) => {
    const hSnap = await tx.get(db().doc(`cash_handovers/${handoverId}`));
    if (!hSnap.exists) throw new AppError(404, 'NOT_FOUND');
    const h = hSnap.data();
    if (h.status !== 'submitted') throw new AppError(409, 'ALREADY_RECEIVED');
    const agent = await tx.get(agentRef(h.agentId));
    if ((agent.data()?.cashInHandPaise || 0) < h.amountPaise) throw new AppError(409, 'EXCEEDS_CASH_IN_HAND');
    const now = new Date();
    tx.update(hSnap.ref, { status: 'received', receivedBy: adminId, receivedAt: now });
    tx.update(agentRef(h.agentId), { cashInHandPaise: FieldValue.increment(-h.amountPaise) });
    audit(tx, { type: 'cash_handover_received', uid: adminId, meta: { handoverId, agentId: h.agentId, amountPaise: h.amountPaise } });
    return handoverView({ ...h, status: 'received', receivedAt: now });
  });
}

const handoverListSchema = z.object({ status: z.enum(['submitted', 'received']).optional(), agentId: z.string().regex(/^[A-Za-z0-9_-]{6,128}$/).optional() }).strict();

async function listHandovers(query) {
  const q = handoverListSchema.parse(query ?? {});
  let ref = db().collection('cash_handovers');
  if (q.agentId) ref = ref.where('agentId', '==', q.agentId);
  if (q.status) ref = ref.where('status', '==', q.status);
  const snap = await ref.orderBy('createdAt', 'desc').limit(200).get();
  return { handovers: snap.docs.map((d) => handoverView(d.data())) };
}

module.exports = { portfolio, loanDetail, recordCash, collect, getCollection, cancelCollection, collectionIdParam, submitHandover, confirmHandover, listHandovers };
