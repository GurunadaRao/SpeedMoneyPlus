// Risk and fraud (I1–I7): blind-index fingerprints, duplicate detection, velocity, watchlist + AML name screening,
// bureau pull, a weighted risk score, and chargebacks. Raw PAN / Aadhaar / account numbers are never stored here: only a keyed
// HMAC (a "blind index") that can be matched but not reversed.
//   risk_fingerprints/{fp}/owners/{uid}  = { uid, loanId, kind, at }          who has used this identifier
//   watchlist/{fp}                       = { fp, kind, action: block|review, reason, tail, active, addedBy, addedAt }
//   risk_assessments/{loanId}            = { loanId, uid, score, band, block, signals[], bureau, assessedAt, trigger }
//   chargebacks/{chb_…}                  = { chargebackId, paymentId, loanId, status: open|won|lost, reason, reference, openedBy }
// A "block" watchlist hit stops approval (RISK_BLOCKED); every other signal only informs the reviewer.
// ponytail: the blind-index key is the oldest PII master key; rotating that key means rebuilding fingerprints.
const crypto = require('node:crypto');
const { z } = require('zod');
const { db } = require('../config/firebase');
const config = require('../config');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { dto } = require('../security/dto');
const { getPii } = require('../security/pii');
const { newId, ID, loanRef, piiContext } = require('../loans/common');
const payments = require('../loans/payments.service');
const { getBureau } = require('./bureau');

const KINDS = ['pan', 'aadhaar', 'phone', 'bank', 'name'];
const WEIGHTS = {
  duplicate_pan: 40, duplicate_aadhaar: 40, duplicate_phone: 20, duplicate_bank: 30,
  watchlist_review: 50, watchlist_block: 100, velocity: 20, bureau_low: 25, bureau_very_low: 40, high_obligation: 20, bureau_unavailable: 5,
};
const POLICY = { velocityDays: 30, velocityMax: 3, bureauLow: 600, bureauVeryLow: 500, obligationBps: 5000, reviewBand: 30, highBand: 60 };

const norm = (kind, v) => {
  const s = String(v).trim();
  if (kind === 'name') return s.toLowerCase().replace(/[^\p{L}\s]/gu, '').split(/\s+/).filter(Boolean).sort().join(' '); // order-insensitive
  if (kind === 'phone') return s.replace(/\D/g, '').slice(-10);
  return s.toUpperCase().replace(/\s+/g, '');
};
function fp(kind, value) {
  const keys = config.pii.keys;
  const key = keys[Math.min(...Object.keys(keys).map(Number))];
  return crypto.createHmac('sha256', key).update(`blind:${kind}:${norm(kind, value)}`).digest('hex');
}
const tailOf = (kind, v) => (kind === 'name' ? null : `…${norm(kind, v).slice(-4)}`);

const owners = (f) => db().collection(`risk_fingerprints/${f}/owners`);
const watch = () => db().collection('watchlist');
const assessments = () => db().collection('risk_assessments');

const watchView = dto({ fp: true, kind: true, action: true, reason: true, tail: true, active: true, addedAt: true });
const assessmentView = dto({
  loanId: true, score: true, band: true, block: true, trigger: true, assessedAt: true,
  signals: [{ code: true, weight: true, detail: true }], bureau: { score: true, source: true },
});

// ── watchlist (I6) / AML screening (I3) ──
const watchSchema = z.object({
  kind: z.enum(KINDS), value: z.string().trim().min(3).max(120), action: z.enum(['block', 'review']),
  reason: z.string().trim().min(5).max(300),
}).strict();

async function addWatch(adminId, raw) {
  const b = watchSchema.parse(raw);
  const f = fp(b.kind, b.value);
  const now = new Date();
  await db().runTransaction(async (tx) => {
    tx.set(watch().doc(f), { fp: f, kind: b.kind, action: b.action, reason: b.reason, tail: tailOf(b.kind, b.value), active: true, addedBy: adminId, addedAt: now });
    audit(tx, { type: 'watchlist_added', uid: adminId, meta: { kind: b.kind, action: b.action, reason: b.reason } });
  });
  return watchView({ fp: f, kind: b.kind, action: b.action, reason: b.reason, tail: tailOf(b.kind, b.value), active: true, addedAt: now });
}

async function removeWatch(adminId, f, raw) {
  const { reason } = z.object({ reason: z.string().trim().min(5).max(300) }).strict().parse(raw);
  if (!/^[a-f0-9]{64}$/.test(f)) throw new AppError(404, 'NOT_FOUND');
  await db().runTransaction(async (tx) => {
    const s = await tx.get(watch().doc(f));
    if (!s.exists || !s.data().active) throw new AppError(404, 'NOT_FOUND');
    tx.update(s.ref, { active: false, removedBy: adminId, removedAt: new Date(), removeReason: reason });
    audit(tx, { type: 'watchlist_removed', uid: adminId, meta: { kind: s.data().kind, reason } });
  });
  return { removed: true };
}

async function listWatch({ active = 'true' } = {}) {
  const snap = await watch().where('active', '==', active !== 'false').limit(200).get();
  return { entries: snap.docs.map((d) => watchView(d.data())) };
}

// ── assessment (I1, I2, I4, I5) ──
async function identifiersOf(loanId) {
  const [loanSnap, piiSnap] = await Promise.all([loanRef(loanId).get(), db().doc(`loan_pii/${loanId}`).get()]);
  if (!loanSnap.exists) throw new AppError(404, 'NOT_FOUND');
  const loan = loanSnap.data();
  const user = (await db().doc(`users/${loan.uid}`).get()).data() || {};
  const pii = piiSnap.data() || {};
  const dec = (field) => (pii[field] ? getPii().decrypt(pii[field], piiContext(loanId, field)) : null);
  const name = `${user.firstName || ''} ${user.lastName || ''}`.trim();
  return { loan, ids: { pan: dec('pan'), aadhaar: dec('aadhaar'), bank: dec('bankAccount'), phone: user.phone || null, name: name || null }, name };
}

async function assess(loanId, { trigger = 'manual' } = {}) {
  const { loan, ids, name } = await identifiersOf(loanId);
  const signals = [];
  const add = (code, detail) => signals.push({ code, weight: WEIGHTS[code], detail: detail ?? null });
  const now = new Date();

  const fps = Object.entries(ids).filter(([, v]) => v).map(([kind, v]) => [kind, fp(kind, v)]);
  // register this customer as an owner, then see who else owns the same identifier
  for (const [kind, f] of fps) {
    if (kind === 'name') continue;
    await owners(f).doc(loan.uid).set({ uid: loan.uid, loanId, kind, at: now }, { merge: true });
    const others = (await owners(f).limit(5).get()).docs.filter((d) => d.id !== loan.uid);
    if (others.length) add(`duplicate_${kind}`, `${others.length} other customer(s) share this ${kind}`);
  }
  // watchlist / AML
  const hits = (await Promise.all(fps.map(async ([, f]) => watch().doc(f).get()))).filter((s) => s.exists && s.data().active).map((s) => s.data());
  for (const hit of hits) add(hit.action === 'block' ? 'watchlist_block' : 'watchlist_review', `${hit.kind} match: ${hit.reason}`);
  // velocity
  const since = new Date(now.getTime() - POLICY.velocityDays * 86400e3);
  const recent = await db().collection('loans').where('uid', '==', loan.uid).where('createdAt', '>=', since).limit(20).get();
  if (recent.size > POLICY.velocityMax) add('velocity', `${recent.size} applications in ${POLICY.velocityDays} days`);
  // obligation vs income
  const income = loan.employment?.monthlyIncomePaise;
  const monthly = loan.quote?.totalPayablePaise && loan.terms?.tenureMonths ? Math.round(loan.quote.totalPayablePaise / loan.terms.tenureMonths) : null;
  if (income && monthly && monthly * 10000 > income * POLICY.obligationBps) add('high_obligation', 'monthly repayment above half of stated income');
  // bureau
  let bureau = null;
  if (ids.pan) {
    try {
      bureau = await getBureau().pull({ pan: ids.pan, name, phone: ids.phone });
      if (bureau.score < POLICY.bureauVeryLow) add('bureau_very_low', `bureau score ${bureau.score}`);
      else if (bureau.score < POLICY.bureauLow) add('bureau_low', `bureau score ${bureau.score}`);
    } catch { add('bureau_unavailable'); }
  }

  const score = Math.min(100, signals.reduce((s, x) => s + x.weight, 0));
  const doc = {
    loanId, uid: loan.uid, score, band: score >= POLICY.highBand ? 'high' : score >= POLICY.reviewBand ? 'medium' : 'low',
    block: signals.some((s) => s.code === 'watchlist_block'), signals, bureau: bureau ? { score: bureau.score, source: bureau.source } : null,
    trigger, assessedAt: now,
  };
  await db().runTransaction(async (tx) => {
    tx.set(assessments().doc(loanId), doc);
    tx.create(db().collection(`risk_assessments/${loanId}/runs`).doc(), doc);
    if (doc.block) audit(tx, { type: 'risk_blocked', uid: loan.uid, meta: { loanId, score } });
  });
  return assessmentView(doc);
}

async function getAssessment(loanId) {
  const s = await assessments().doc(loanId).get();
  if (!s.exists) throw new AppError(404, 'NOT_FOUND');
  return assessmentView(s.data());
}

// Best-effort run after KYC submission: a failure here must never fail the customer's request.
async function assessQuietly(loanId, trigger) {
  try { return await assess(loanId, { trigger }); } catch (e) { console.error('risk assessment failed', loanId, e.code || e.message); return null; }
}

// Fresh check at approval time (the watchlist may have changed since KYC).
async function gate(loanId) {
  const a = await assess(loanId, { trigger: 'approval' });
  if (a.block) throw new AppError(422, 'RISK_BLOCKED', 'This application matches a blocking watchlist entry.');
  return a;
}

// ── chargebacks (I7) ──
const chargebackSchema = z.object({ reason: z.string().trim().min(5).max(300), reference: z.string().trim().min(3).max(80) }).strict();
const chargebackView = dto({ chargebackId: true, paymentId: true, loanId: true, status: true, reason: true, reference: true, openedAt: true, resolvedAt: true, resolution: true });

// The disputed payment is reversed straight away (the money is not ours), then the dispute is tracked to its outcome.
async function openChargeback(adminId, paymentId, raw) {
  const b = chargebackSchema.parse(raw);
  const pay = await db().doc(`loan_payments/${paymentId}`).get();
  if (!pay.exists) throw new AppError(404, 'NOT_FOUND');
  const existing = await db().collection('chargebacks').where('paymentId', '==', paymentId).limit(1).get();
  if (!existing.empty) throw new AppError(409, 'CHARGEBACK_EXISTS');
  await payments.reverse(adminId, paymentId, { reason: `Chargeback: ${b.reason}` });
  const chargebackId = newId('chb');
  const doc = { chargebackId, paymentId, loanId: pay.data().loanId, uid: pay.data().uid, status: 'open', reason: b.reason, reference: b.reference, openedBy: adminId, openedAt: new Date() };
  await db().runTransaction(async (tx) => {
    tx.create(db().doc(`chargebacks/${chargebackId}`), doc);
    audit(tx, { type: 'chargeback_opened', uid: adminId, meta: { chargebackId, paymentId, loanId: doc.loanId } });
  });
  return chargebackView(doc);
}

async function resolveChargeback(adminId, chargebackId, raw) {
  const b = z.object({ outcome: z.enum(['won', 'lost']), note: z.string().trim().max(300).optional() }).strict().parse(raw);
  if (!ID('chb').test(chargebackId)) throw new AppError(404, 'NOT_FOUND');
  let out;
  await db().runTransaction(async (tx) => {
    const s = await tx.get(db().doc(`chargebacks/${chargebackId}`));
    if (!s.exists) throw new AppError(404, 'NOT_FOUND');
    if (s.data().status !== 'open') throw new AppError(409, 'ALREADY_RESOLVED');
    const upd = { status: b.outcome, resolution: b.note ?? null, resolvedBy: adminId, resolvedAt: new Date() };
    tx.update(s.ref, upd);
    audit(tx, { type: 'chargeback_resolved', uid: adminId, meta: { chargebackId, outcome: b.outcome } });
    out = { ...s.data(), ...upd };
  });
  return chargebackView(out); // "won" means the bank sided with us: staff re-record the payment if the customer still owes it
}

async function listChargebacks({ status } = {}) {
  let q = db().collection('chargebacks');
  if (status) q = q.where('status', '==', z.enum(['open', 'won', 'lost']).parse(status));
  const snap = await q.orderBy('openedAt', 'desc').limit(100).get();
  return { chargebacks: snap.docs.map((d) => chargebackView(d.data())) };
}

module.exports = { fp, addWatch, removeWatch, listWatch, assess, assessQuietly, getAssessment, gate, openChargeback, resolveChargeback, listChargebacks, KINDS, POLICY };
