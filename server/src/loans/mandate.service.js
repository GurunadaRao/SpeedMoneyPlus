// Auto-debit mandates and instalment debits (C6–C9), behind the provider interface in mandate.provider.js.
//   mandates/{mnd_…}        = { mndId, loanId, uid, status: pending|active|paused|cancelled|failed, maxAmountPaise, startDate, endDate, providerRef,
//                               bounceCount, reason, createdAt, activatedAt }
//   mandate_locks/{loanId}  = { mndId }   one live (pending|active|paused) mandate per loan
//   mandate_debits/{dbt_…}  = { dbtId, mndId, loanId, uid, n, dueDate, amountPaise, status: presented|success|bounced|failed|needs_review,
//                               providerDebitRef, reason, paymentId, createdAt, resolvedAt }    one attempt per instalment per day
//   mandate_events/{eventId} callbacks already handled (the vendor retries; each event applies once)
// A debit is only ever created by the daily job (or a staff "present now"); its outcome arrives by callback:
//   debit.success → a normal payment on the loan (channel `nach`), exactly once;  debit.bounced → counted, optional fee, mandate pauses
//   after `nach.maxBounces`;  a success that cannot be applied (loan already settled, amount differs) is parked as `needs_review`.
const crypto = require('node:crypto');
const { z } = require('zod');
const { db } = require('../config/firebase');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { notifyCustomer, notifyAdmins, notifyAgent } = require('../lib/notify');
const { bump } = require('../lib/versioned');
const { dto } = require('../security/dto');
const ops = require('../ops/ops.service');
const payments = require('./payments.service');
const { getMandateProvider } = require('./mandate.provider');
const { newId, ID, loanRef, istDate } = require('./common');
const { ownedLoan } = require('./application.service');

const { installmentsOf, summarize, RETRIES } = payments;
const LIVE = ['pending', 'active', 'paused'];
const owing = (i) => i.duePaise - i.paidPaise;
const mandates = () => db().collection('mandates');
const debits = () => db().collection('mandate_debits');
const lockRef = (loanId) => db().doc(`mandate_locks/${loanId}`);
const sha = (s) => crypto.createHash('sha256').update(s).digest('hex');

const view = dto({ mndId: true, loanId: true, status: true, maxAmountPaise: true, startDate: true, endDate: true, bounceCount: true, reason: true, createdAt: true, activatedAt: true });
const debitView = dto({ dbtId: true, mndId: true, loanId: true, n: true, dueDate: true, amountPaise: true, status: true, reason: true, paymentId: true, createdAt: true, resolvedAt: true });

async function ownMandate(uid, loanId) {
  await ownedLoan(uid, loanId);
  const latest = (await mandates().where('loanId', '==', loanId).orderBy('createdAt', 'desc').limit(1).get()).docs[0]?.data() ?? null;
  const recent = latest ? (await debits().where('mndId', '==', latest.mndId).orderBy('createdAt', 'desc').limit(10).get()).docs.map((d) => debitView(d.data())) : [];
  return { mandate: latest ? view(latest) : null, debits: recent };
}

const registerSchema = z.object({ consent: z.literal(true) }).strict(); // the customer must say yes explicitly

async function register(uid, loanId, raw) {
  registerSchema.parse(raw);
  const provider = getMandateProvider();
  const mndId = newId('mnd');
  const now = new Date();
  const m = await db().runTransaction(async (tx) => {
    const [snap, lock, instSnap] = await Promise.all([tx.get(loanRef(loanId)), tx.get(lockRef(loanId)), tx.get(installmentsOf(loanId))]);
    if (!snap.exists || snap.data().uid !== uid || snap.data().deletedAt) throw new AppError(404, 'NOT_FOUND');
    if (snap.data().status !== 'ACTIVE') throw new AppError(409, 'LOAN_NOT_ACTIVE');
    if (lock.exists) throw new AppError(409, 'MANDATE_EXISTS');
    const insts = instSnap.docs.map((d) => d.data());
    const last = insts.map((i) => i.dueDate).sort().at(-1);
    const mandate = {
      mndId, loanId, uid, status: 'pending', providerRef: null, bounceCount: 0, createdAt: now,
      maxAmountPaise: Math.max(...insts.map((i) => i.duePaise)) + 50_000, // the largest instalment plus room for a late fee
      startDate: istDate(now), endDate: new Date(Date.parse(`${last}T00:00:00Z`) + 30 * 864e5).toISOString().slice(0, 10),
    };
    tx.create(mandates().doc(mndId), mandate);
    tx.create(lockRef(loanId), { mndId });
    audit(tx, { type: 'mandate_requested', uid, meta: { loanId, mndId } });
    return mandate;
  });
  try {
    const { providerRef } = await provider.register({ mndId, loanId, maxAmountPaise: m.maxAmountPaise, startDate: m.startDate, endDate: m.endDate, frequency: 'monthly' });
    await mandates().doc(mndId).update({ providerRef });
  } catch (e) {
    await db().runTransaction(async (tx) => {
      tx.update(mandates().doc(mndId), { status: 'failed', reason: String(e.code ?? 'PROVIDER_ERROR').slice(0, 60) });
      tx.delete(lockRef(loanId));
    });
    throw e instanceof AppError ? e : new AppError(502, 'MANDATE_UNAVAILABLE');
  }
  return view(m);
}

async function cancelMandate(actor, mndId, { reason = 'Cancelled by the customer' } = {}) {
  const s = await mandates().doc(mndId).get();
  if (!s.exists) throw new AppError(404, 'NOT_FOUND');
  const m = s.data();
  if (!LIVE.includes(m.status)) throw new AppError(409, 'MANDATE_NOT_LIVE');
  if (m.providerRef) await getMandateProvider().cancel({ providerRef: m.providerRef }); // a failure here leaves the mandate as it was
  await db().runTransaction(async (tx) => {
    const cur = await tx.get(mandates().doc(mndId));
    if (!LIVE.includes(cur.data().status)) return;
    tx.update(mandates().doc(mndId), { status: 'cancelled', reason, cancelledBy: actor, cancelledAt: new Date() });
    tx.delete(lockRef(m.loanId));
    notifyCustomer(tx, m.uid, { type: 'mandate_cancelled', requestId: m.loanId, title: 'Auto-debit cancelled', body: 'Automatic instalment payments are switched off for your loan.' });
    audit(tx, { type: 'mandate_cancelled', uid: actor, meta: { loanId: m.loanId, mndId } });
  });
  return { mndId, status: 'cancelled' };
}

async function cancelOwn(uid, loanId) {
  await ownedLoan(uid, loanId);
  const lock = await lockRef(loanId).get();
  if (!lock.exists) throw new AppError(404, 'NOT_FOUND');
  return cancelMandate(uid, lock.data().mndId);
}

async function cancelAdmin(adminId, mndId, raw) {
  if (typeof mndId !== 'string' || !ID('mnd').test(mndId)) throw new AppError(404, 'NOT_FOUND');
  const b = z.object({ reason: z.string().trim().min(5).max(300) }).strict().parse(raw);
  return cancelMandate(adminId, mndId, b);
}

async function list(query) {
  const q = z.object({ status: z.enum(['pending', 'active', 'paused', 'cancelled', 'failed']).optional(), loanId: z.string().regex(ID('ln')).optional() }).strict().parse(query ?? {});
  let ref = mandates();
  if (q.status) ref = ref.where('status', '==', q.status);
  if (q.loanId) ref = ref.where('loanId', '==', q.loanId);
  return { mandates: (await ref.orderBy('createdAt', 'desc').limit(100).get()).docs.map((d) => view(d.data())) };
}

// ── presenting debits ──
// One debit for the oldest open instalment once it is due; at most one attempt per instalment per day.
async function presentForLoan(loanId, now = new Date()) {
  const lock = await lockRef(loanId).get();
  if (!lock.exists) return null;
  const m = (await mandates().doc(lock.data().mndId).get()).data();
  const loan = (await loanRef(loanId).get()).data();
  if (m.status !== 'active' || !m.providerRef || loan?.status !== 'ACTIVE') return null;
  const insts = (await installmentsOf(loanId).orderBy('n', 'asc').get()).docs.map((d) => d.data());
  const today = istDate(now);
  const due = insts.find((i) => owing(i) > 0);
  if (!due || due.dueDate > today) return null;
  const prior = (await debits().where('loanId', '==', loanId).where('n', '==', due.n).get()).docs.map((d) => d.data());
  if (prior.some((p) => p.status === 'presented' || p.status === 'needs_review')) return null;
  const dbtId = `dbt_${sha(`${loanId}:${due.n}:${today}`).slice(0, 24)}`;
  const amountPaise = Math.min(owing(due), m.maxAmountPaise);
  try {
    await debits().doc(dbtId).create({ dbtId, mndId: m.mndId, loanId, uid: loan.uid, n: due.n, dueDate: due.dueDate, amountPaise, status: 'presented', providerDebitRef: null, createdAt: now });
  } catch (e) {
    if (e.code === 6) return null; // already tried today
    throw e;
  }
  try {
    const { providerDebitRef } = await getMandateProvider().debit({ mndId: m.mndId, providerRef: m.providerRef, debitId: dbtId, amountPaise, dueDate: due.dueDate });
    await debits().doc(dbtId).update({ providerDebitRef });
    return { dbtId, n: due.n, amountPaise, status: 'presented' };
  } catch (e) { // the vendor never got it: not a bounce, tried again tomorrow
    await debits().doc(dbtId).update({ status: 'failed', reason: String(e.code ?? 'PROVIDER_ERROR').slice(0, 60), resolvedAt: new Date() });
    return { dbtId, n: due.n, amountPaise, status: 'failed' };
  }
}

async function presentDueDebits(now = new Date()) {
  const snap = await mandates().where('status', '==', 'active').limit(500).get();
  let n = 0;
  for (const d of snap.docs) if ((await presentForLoan(d.data().loanId, now))?.status === 'presented') n += 1;
  return n;
}

async function presentNow(adminId, loanId) {
  const out = await presentForLoan(loanId);
  if (!out) throw new AppError(409, 'NO_DEBIT_DUE');
  await db().runTransaction(async (tx) => { audit(tx, { type: 'mandate_debit_presented', uid: adminId, meta: { loanId, dbtId: out.dbtId } }); });
  return out;
}

// ── callbacks ──
const EVENT_ID = /^[A-Za-z0-9_-]{6,100}$/;
const eventSchema = z.object({
  eventId: z.string().regex(EVENT_ID),
  event: z.enum(['mandate.active', 'mandate.rejected', 'mandate.cancelled', 'debit.success', 'debit.bounced']),
  mandateRef: z.string().min(4).max(100).optional(), debitRef: z.string().min(4).max(100).optional(),
  amountPaise: z.number().int().positive().optional(), reason: z.string().max(100).optional(),
}).strict();
const evRef = (id) => db().doc(`mandate_events/${id}`);
const one = async (col, field, value) => (await col.where(field, '==', value).limit(1).get()).docs[0] ?? null;

async function park(eventId, status, extra = {}) {
  await evRef(eventId).create({ eventId, status, at: new Date(), ...extra }).catch((e) => { if (e.code !== 6) throw e; });
  return { ok: true, parked: true };
}

async function onMandateEvent(b) {
  if (!b.mandateRef) throw new AppError(400, 'INVALID_PAYLOAD');
  const hit = await one(mandates(), 'providerRef', b.mandateRef);
  if (!hit) return park(b.eventId, 'unknown_mandate');
  const next = { 'mandate.active': 'active', 'mandate.rejected': 'failed', 'mandate.cancelled': 'cancelled' }[b.event];
  const from = b.event === 'mandate.active' ? ['pending'] : b.event === 'mandate.rejected' ? ['pending'] : LIVE;
  return db().runTransaction(async (tx) => {
    const [ev, ms] = await Promise.all([tx.get(evRef(b.eventId)), tx.get(hit.ref)]);
    if (ev.exists) return { ok: true, duplicate: true };
    const m = ms.data();
    const now = new Date();
    tx.create(evRef(b.eventId), { eventId: b.eventId, status: from.includes(m.status) ? 'applied' : 'ignored', at: now });
    if (!from.includes(m.status)) return { ok: true, ignored: true };
    tx.update(hit.ref, { status: next, ...(next === 'active' ? { activatedAt: now } : { reason: b.reason ?? b.event }) });
    if (next !== 'active') tx.delete(lockRef(m.loanId));
    const text = { active: ['Auto-debit is on', 'Your instalments will now be paid automatically from your bank account.'], failed: ['Auto-debit not set up', 'Your bank did not accept the auto-debit request. You can try again.'], cancelled: ['Auto-debit cancelled', 'Automatic instalment payments were switched off by your bank.'] }[next];
    notifyCustomer(tx, m.uid, { type: `mandate_${next}`, requestId: m.loanId, title: text[0], body: text[1] });
    audit(tx, { type: `mandate_${next}`, uid: 'mandate-callback', meta: { loanId: m.loanId, mndId: m.mndId } });
    return { ok: true, applied: true };
  });
}

async function onDebitSuccess(b) {
  if (!b.debitRef) throw new AppError(400, 'INVALID_PAYLOAD');
  const hit = await one(debits(), 'providerDebitRef', b.debitRef);
  if (!hit) return park(b.eventId, 'unknown_debit');
  try {
    return await db().runTransaction(async (tx) => {
      const [ev, ds] = await Promise.all([tx.get(evRef(b.eventId)), tx.get(hit.ref)]);
      if (ev.exists) return { ok: true, duplicate: true };
      const d = ds.data();
      const now = new Date();
      if (d.status !== 'presented') { tx.create(evRef(b.eventId), { eventId: b.eventId, status: 'ignored', at: now }); return { ok: true, ignored: true }; }
      if (b.amountPaise !== undefined && b.amountPaise !== d.amountPaise) throw new AppError(422, 'AMOUNT_MISMATCH');
      const out = await payments.applyInTx(tx, { loanId: d.loanId, amountPaise: d.amountPaise, channel: 'nach', reference: b.debitRef, recordedBy: { role: 'gateway', uid: 'nach' } });
      tx.update(hit.ref, { status: 'success', paymentId: out.paymentId, resolvedAt: now });
      tx.create(evRef(b.eventId), { eventId: b.eventId, status: 'applied', paymentId: out.paymentId, at: now });
      return { ok: true, applied: true };
    }, RETRIES);
  } catch (e) {
    if (!(e instanceof AppError) || e.status >= 500) throw e;
    // The bank took the money but the loan cannot use it (already settled, amount differs…): staff decide (refund).
    await db().runTransaction(async (tx) => {
      const ev = await tx.get(evRef(b.eventId));
      if (ev.exists) return;
      tx.update(hit.ref, { status: 'needs_review', reason: e.code, resolvedAt: new Date() });
      tx.create(evRef(b.eventId), { eventId: b.eventId, status: 'needs_review', reason: e.code, at: new Date() });
      notifyAdmins(tx, { type: 'payment_needs_review', requestId: hit.id, title: 'Auto-debit needs review', body: 'An auto-debit was collected but could not be applied to a loan. It may need a refund.' });
      audit(tx, { type: 'mandate_debit_needs_review', uid: 'mandate-callback', meta: { dbtId: hit.id, reason: e.code } });
    });
    return { ok: true, parked: true };
  }
}

async function onDebitBounced(b) {
  if (!b.debitRef) throw new AppError(400, 'INVALID_PAYLOAD');
  const hit = await one(debits(), 'providerDebitRef', b.debitRef);
  if (!hit) return park(b.eventId, 'unknown_debit');
  const policy = (await ops.lendingPolicy()).nach;
  return db().runTransaction(async (tx) => {
    const d0 = hit.data();
    const [ev, ds, ms, loanSnap, instSnap] = await Promise.all([tx.get(evRef(b.eventId)), tx.get(hit.ref), tx.get(mandates().doc(d0.mndId)), tx.get(loanRef(d0.loanId)), tx.get(installmentsOf(d0.loanId))]);
    if (ev.exists) return { ok: true, duplicate: true };
    const d = ds.data(); const m = ms.data(); const loan = loanSnap.data();
    const now = new Date();
    tx.create(evRef(b.eventId), { eventId: b.eventId, status: d.status === 'presented' ? 'applied' : 'ignored', at: now });
    if (d.status !== 'presented') return { ok: true, ignored: true };
    const reason = b.reason ?? 'BOUNCED';
    tx.update(hit.ref, { status: 'bounced', reason, resolvedAt: now });
    const bounceCount = m.bounceCount + 1;
    const pause = bounceCount >= policy.maxBounces && m.status === 'active';
    tx.update(ms.ref, { bounceCount, ...(pause ? { status: 'paused', reason: 'TOO_MANY_BOUNCES' } : {}) });
    let feeNote = '';
    if (policy.bounceFeePaise > 0 && loan.status === 'ACTIVE') {
      const insts = instSnap.docs.map((i) => ({ ref: i.ref, ...i.data() })).sort((a, b2) => a.n - b2.n);
      const inst = insts.find((i) => i.n === d.n && owing(i) > 0);
      if (inst) {
        inst.duePaise += policy.bounceFeePaise; inst.bounceFeePaise = (inst.bounceFeePaise || 0) + policy.bounceFeePaise;
        tx.update(inst.ref, { duePaise: inst.duePaise, bounceFeePaise: inst.bounceFeePaise });
        bump(tx, loanRef(d.loanId), loan, { summary: { ...loan.summary, ...summarize(insts, now) } }, { now });
        feeNote = ' A bounce fee was added.';
      }
    }
    notifyCustomer(tx, d.uid, { type: 'debit_bounced', requestId: d.loanId, title: 'Auto-debit failed', body: `Your bank could not collect your instalment. Please pay in the app.${feeNote}` });
    notifyAdmins(tx, { type: 'debit_bounced', requestId: d.loanId, title: 'Auto-debit bounced', body: pause ? 'An auto-debit bounced and the mandate was paused.' : 'An auto-debit bounced.' });
    if (loan.assignedAgentId) notifyAgent(tx, loan.assignedAgentId, { type: 'debit_bounced', requestId: d.loanId, title: 'Auto-debit bounced', body: 'A customer on your list had an auto-debit bounce.' });
    audit(tx, { type: 'mandate_debit_bounced', uid: 'mandate-callback', meta: { loanId: d.loanId, dbtId: d.dbtId, reason, paused: pause } });
    return { ok: true, applied: true, paused: pause };
  }, RETRIES);
}

async function handleCallback(rawBody) {
  let json;
  try { json = JSON.parse(rawBody.toString('utf8')); } catch { throw new AppError(400, 'INVALID_PAYLOAD'); }
  const parsed = eventSchema.safeParse(json);
  if (!parsed.success) throw new AppError(400, 'INVALID_PAYLOAD');
  const b = parsed.data;
  if (b.event === 'debit.success') return onDebitSuccess(b);
  if (b.event === 'debit.bounced') return onDebitBounced(b);
  return onMandateEvent(b);
}

async function listDebits(query) {
  const q = z.object({ loanId: z.string().regex(ID('ln')).optional(), status: z.enum(['presented', 'success', 'bounced', 'failed', 'needs_review']).optional() }).strict().parse(query ?? {});
  let ref = debits();
  if (q.loanId) ref = ref.where('loanId', '==', q.loanId);
  if (q.status) ref = ref.where('status', '==', q.status);
  return { debits: (await ref.orderBy('createdAt', 'desc').limit(100).get()).docs.map((d) => debitView(d.data())) };
}

module.exports = { ownMandate, register, cancelOwn, cancelAdmin, list, listDebits, presentForLoan, presentDueDebits, presentNow, handleCallback };
