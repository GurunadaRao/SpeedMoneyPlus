// Phase 4 M14: refunds for gateway money that must go back — a payment parked for review (second capture, loan already
// repaid, wrong amount, unknown order) or an online payment staff reversed.
//   refunds/{sha(gatewayPaymentId)} = { gatewayPaymentId, amountPaise, status: pending|processed|failed, gatewayRefundId, reason, requestedBy, createdAt }
// One refund per gateway payment (the doc id is the idempotency key). A payment that is still counted on a loan's ledger can
// never be refunded: reverse it first, so the books and the bank always agree.
const crypto = require('node:crypto');
const { z } = require('zod');
const { db } = require('../config/firebase');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { dto } = require('../security/dto');
const { getGateway } = require('./gateway');
const { sha256 } = require('./common');

const GW_ID = z.string().min(4).max(60);
const refundRef = (gwId) => db().doc(`refunds/${crypto.createHash('sha256').update(gwId).digest('hex').slice(0, 40)}`);

const reviewView = dto({ eventId: true, status: true, reason: true, gatewayPaymentId: true, gatewayOrderId: true, amountPaise: true, resolution: true, createdAt: true });
const mismatchView = dto({ paymentId: true, loanId: true, gatewayPaymentId: true, amountPaise: true, reason: true, status: true, createdAt: true });

// Everything waiting for a person: parked gateway payments and reconciliation mismatches.
async function listReviews() {
  const [parked, mismatches] = await Promise.all([
    db().collection('webhook_events').where('status', '==', 'needs_review').orderBy('createdAt', 'desc').limit(100).get(),
    db().collection('payment_mismatches').where('status', '==', 'open').orderBy('createdAt', 'desc').limit(100).get(),
  ]);
  return { parked: parked.docs.map((d) => reviewView(d.data())), mismatches: mismatches.docs.map((d) => mismatchView(d.data())) };
}

const refundSchema = z.object({ gatewayPaymentId: GW_ID, amountPaise: z.number().int().min(1).optional(), reason: z.string().trim().min(5).max(300) }).strict();

async function refund(adminId, raw) {
  const b = refundSchema.parse(raw);
  const ledger = await db().doc(`payment_refs/online_${sha256(b.gatewayPaymentId).slice(0, 40)}`).get();
  if (ledger.exists) {
    const pay = (await db().doc(`loan_payments/${ledger.data().paymentId}`).get()).data();
    if (pay?.status === 'completed') throw new AppError(409, 'PAYMENT_IN_LEDGER'); // reverse it on the loan first
  }
  const gw = getGateway();
  const p = await gw.fetchPayment(b.gatewayPaymentId);
  if (!p) throw new AppError(404, 'PAYMENT_NOT_FOUND');
  if (p.status !== 'captured') throw new AppError(409, 'PAYMENT_NOT_REFUNDABLE');
  const amountPaise = b.amountPaise ?? p.amount;
  if (amountPaise > p.amount) throw new AppError(422, 'AMOUNT_EXCEEDS_PAYMENT');

  const ref = refundRef(b.gatewayPaymentId);
  await db().runTransaction(async (tx) => {
    const cur = await tx.get(ref);
    if (cur.exists && cur.data().status !== 'failed') throw new AppError(409, 'ALREADY_REFUNDED');
    tx.set(ref, { gatewayPaymentId: b.gatewayPaymentId, amountPaise, status: 'pending', reason: b.reason, requestedBy: adminId, createdAt: new Date() });
  });
  let out;
  try {
    out = await gw.refund(b.gatewayPaymentId, amountPaise);
  } catch (e) {
    await ref.update({ status: 'failed', error: String(e.code || e.message).slice(0, 100) }); // can be retried
    throw e;
  }
  const now = new Date();
  const parked = await db().collection('webhook_events').where('gatewayPaymentId', '==', b.gatewayPaymentId).get();
  const batch = db().batch();
  batch.update(ref, { status: 'processed', gatewayRefundId: out.id, processedAt: now });
  parked.docs.forEach((d) => batch.update(d.ref, { status: 'resolved', resolution: 'refunded', resolvedBy: adminId, resolvedAt: now }));
  batch.create(db().collection('audit_events').doc(), { type: 'payment_refunded', uid: adminId, meta: { gatewayPaymentId: b.gatewayPaymentId, amountPaise, reason: b.reason }, at: now });
  await batch.commit();
  return { refundId: out.id, amountPaise, status: 'processed' };
}

const resolveSchema = z.object({ note: z.string().trim().min(5).max(300) }).strict();

// A parked payment dealt with outside the system (e.g. applied by hand): close the review with a note.
async function resolve(adminId, eventId, raw) {
  if (typeof eventId !== 'string' || !/^[A-Za-z0-9_-]{6,120}$/.test(eventId)) throw new AppError(404, 'NOT_FOUND');
  const b = resolveSchema.parse(raw);
  await db().runTransaction(async (tx) => {
    const ref = db().doc(`webhook_events/${eventId}`);
    const s = await tx.get(ref);
    if (!s.exists) throw new AppError(404, 'NOT_FOUND');
    if (s.data().status !== 'needs_review') throw new AppError(409, 'ALREADY_RESOLVED');
    const now = new Date();
    tx.update(ref, { status: 'resolved', resolution: 'handled_manually', resolutionNote: b.note, resolvedBy: adminId, resolvedAt: now });
    audit(tx, { type: 'payment_review_resolved', uid: adminId, meta: { eventId } });
  });
  return { eventId, status: 'resolved' };
}

module.exports = { listReviews, refund, resolve };
