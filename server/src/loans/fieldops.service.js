// Agent field operations (G4–G10): visit log, promise-to-pay, follow-ups, contact history, monthly targets,
// performance and the conduct-guidelines acknowledgement. An agent only touches loans assigned to them (404 otherwise).
//   agent_visits/{vis_…}   = { visitId, agentId, loanId, outcome, note, geo?, promise?, followUpOn?, createdAt }
//     id derives from (agent, Idempotency-Key): a retry returns the same visit.
//   promises/{prm_…}       = { promiseId, loanId, agentId, visitId, amountPaise, promiseDate, status: open|kept|broken, createdAt, settledAt }
//   agent_targets/{agentId_YYYY-MM} = { agentId, month, collectionPaise, visits, setBy, updatedAt }
//   conduct_acks/{agentId} = { agentId, version, ackedAt }       config.policy.conductVersion is the current version
const { z } = require('zod');
const { db } = require('../config/firebase');
const config = require('../config');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { dto } = require('../security/dto');
const { ID, loanRef, istDate, sha256 } = require('./common');

const DAY = 86400e3;
const OUTCOMES = ['met_paid', 'met_promised', 'met_refused', 'not_home', 'wrong_address', 'phone_unreachable', 'other'];
const day = z.string().regex(/^\d{4}-\d{2}-\d{2}$/).refine((s) => !Number.isNaN(Date.parse(s)), 'invalid date');
const visitSchema = z.object({
  loanId: z.string().regex(ID('ln')), outcome: z.enum(OUTCOMES), note: z.string().trim().max(500).optional(),
  geo: z.object({ lat: z.number().min(-90).max(90), lng: z.number().min(-180).max(180) }).strict().optional(),
  promiseAmountPaise: z.number().int().min(100).optional(), promiseDate: day.optional(), followUpOn: day.optional(),
}).strict().superRefine((b, c) => {
  if (b.outcome === 'met_promised' && !(b.promiseAmountPaise && b.promiseDate)) c.addIssue({ code: 'custom', path: ['promiseDate'], message: 'a promise needs an amount and a date' });
  if (b.outcome !== 'met_promised' && (b.promiseAmountPaise || b.promiseDate)) c.addIssue({ code: 'custom', path: ['promiseDate'], message: 'only a promised outcome carries a promise' });
});
const monthRe = /^\d{4}-(0[1-9]|1[0-2])$/;
const targetSchema = z.object({ month: z.string().regex(monthRe), collectionPaise: z.number().int().min(0), visits: z.number().int().min(0).max(10000) }).strict();

const visitView = dto({ visitId: true, loanId: true, agentId: true, outcome: true, note: true, geo: { lat: true, lng: true }, promiseId: true, followUpOn: true, createdAt: true });
const promiseView = dto({ promiseId: true, loanId: true, amountPaise: true, promiseDate: true, status: true, createdAt: true, settledAt: true });

const visits = () => db().collection('agent_visits');
const promises = () => db().collection('promises');

// ── G4 / G5 / G6 ──
async function logVisit(agentUid, raw, idemKey) {
  const b = visitSchema.parse(raw);
  if (!idemKey) throw new AppError(400, 'IDEMPOTENCY_KEY_REQUIRED');
  const visitId = `vis_${sha256(`${agentUid}\n${idemKey}`).slice(0, 24)}`;
  const today = istDate();
  if (b.promiseDate && (b.promiseDate < today || b.promiseDate > istDate(new Date(Date.now() + 30 * DAY)))) throw new AppError(422, 'INVALID_PROMISE_DATE', 'a promise must fall within the next 30 days');
  if (b.followUpOn && (b.followUpOn < today || b.followUpOn > istDate(new Date(Date.now() + 60 * DAY)))) throw new AppError(422, 'INVALID_FOLLOW_UP', 'follow up within the next 60 days');
  const requestHash = sha256(JSON.stringify(b));
  return db().runTransaction(async (tx) => {
    const [loanSnap, existing] = await Promise.all([tx.get(loanRef(b.loanId)), tx.get(visits().doc(visitId))]);
    if (existing.exists) {
      if (existing.data().requestHash !== requestHash) throw new AppError(422, 'IDEMPOTENCY_KEY_REUSED');
      return visitView(existing.data());
    }
    const loan = loanSnap.data();
    if (!loanSnap.exists || loan.assignedAgentId !== agentUid || loan.deletedAt || loan.status !== 'ACTIVE') throw new AppError(404, 'NOT_FOUND');
    const now = new Date();
    let promiseId = null;
    if (b.outcome === 'met_promised') {
      promiseId = `prm_${sha256(visitId).slice(0, 24)}`;
      tx.create(promises().doc(promiseId), { promiseId, loanId: b.loanId, uid: loan.uid, agentId: agentUid, visitId, amountPaise: b.promiseAmountPaise, promiseDate: b.promiseDate, status: 'open', createdAt: now });
    }
    const doc = {
      visitId, agentId: agentUid, loanId: b.loanId, uid: loan.uid, outcome: b.outcome, note: b.note ?? null, geo: b.geo ?? null,
      promiseId, followUpOn: b.followUpOn ?? b.promiseDate ?? null, requestHash, createdAt: now,
    };
    tx.create(visits().doc(visitId), doc);
    audit(tx, { type: 'agent_visit_logged', uid: agentUid, meta: { loanId: b.loanId, visitId, outcome: b.outcome } });
    return visitView(doc);
  });
}

// Open promises and follow-ups due on or before `date` (default today), for the agent's own loans.
async function followUps(agentUid, query = {}) {
  const date = query.date ? day.parse(query.date) : istDate();
  const [pr, vs, recent] = await Promise.all([
    promises().where('agentId', '==', agentUid).where('status', '==', 'open').where('promiseDate', '<=', date).limit(100).get(),
    visits().where('agentId', '==', agentUid).where('followUpOn', '<=', date).orderBy('followUpOn', 'asc').limit(100).get(),
    visits().where('agentId', '==', agentUid).orderBy('createdAt', 'desc').limit(300).get(),
  ]);
  // A follow-up stays listed until a later visit to the same loan happens.
  const latest = new Map();
  for (const d of recent.docs) if (!latest.has(d.data().loanId)) latest.set(d.data().loanId, d.id);
  return {
    date,
    promises: pr.docs.map((d) => promiseView(d.data())),
    followUps: vs.docs.filter((d) => latest.get(d.data().loanId) === d.id).map((d) => visitView(d.data())),
  };
}

// Contact history of one loan: every visit by any agent, newest first. Agents see only their own loans.
async function history(loanId, { agentUid } = {}) {
  const snap = await loanRef(loanId).get();
  if (!snap.exists || (agentUid && snap.data().assignedAgentId !== agentUid)) throw new AppError(404, 'NOT_FOUND');
  const [vs, pr] = await Promise.all([
    visits().where('loanId', '==', loanId).orderBy('createdAt', 'desc').limit(100).get(),
    promises().where('loanId', '==', loanId).orderBy('createdAt', 'desc').limit(50).get(),
  ]);
  return { visits: vs.docs.map((d) => visitView(d.data())), promises: pr.docs.map((d) => promiseView(d.data())) };
}

// Daily job: an open promise whose date has passed is kept when the loan received at least the promised amount since it
// was made (reversed payments do not count), otherwise broken.
async function settlePromises(now = new Date()) {
  const snap = await promises().where('status', '==', 'open').where('promiseDate', '<', istDate(now)).limit(200).get();
  let n = 0;
  for (const d of snap.docs) {
    const p = d.data();
    const pays = await db().collection('loan_payments').where('loanId', '==', p.loanId).where('createdAt', '>=', p.createdAt).get();
    const got = pays.docs.map((x) => x.data()).filter((x) => x.status === 'completed').reduce((s, x) => s + x.amountPaise, 0);
    n += await db().runTransaction(async (tx) => {
      const s = await tx.get(d.ref);
      if (s.data().status !== 'open') return 0;
      tx.update(d.ref, { status: got >= p.amountPaise ? 'kept' : 'broken', settledAt: now, receivedPaise: got });
      return 1;
    });
  }
  return n;
}

// ── G8 targets and performance ──
async function setTarget(adminId, agentId, raw) {
  const b = targetSchema.parse(raw);
  const a = await db().doc(`agents/${agentId}`).get();
  if (!a.exists) throw new AppError(404, 'NOT_FOUND');
  const doc = { agentId, month: b.month, collectionPaise: b.collectionPaise, visits: b.visits, setBy: adminId, updatedAt: new Date() };
  await db().runTransaction(async (tx) => {
    tx.set(db().doc(`agent_targets/${agentId}_${b.month}`), doc);
    audit(tx, { type: 'agent_target_set', uid: adminId, meta: { agentId, month: b.month, collectionPaise: b.collectionPaise, visits: b.visits } });
  });
  return { agentId, month: b.month, collectionPaise: b.collectionPaise, visits: b.visits };
}

async function performance(agentId, month = istDate().slice(0, 7)) {
  if (!monthRe.test(month)) throw new AppError(400, 'VALIDATION_ERROR', 'month must be YYYY-MM');
  const [y, m] = month.split('-').map(Number); // IST month bounds
  const from = new Date(Date.UTC(y, m - 1, 1) - 19800e3);
  const to = new Date(Date.UTC(y, m, 1) - 19800e3);
  const [target, cols, vs, pr] = await Promise.all([
    db().doc(`agent_targets/${agentId}_${month}`).get(),
    db().collection('agent_collections').where('agentId', '==', agentId).where('createdAt', '>=', from).where('createdAt', '<', to).get(),
    visits().where('agentId', '==', agentId).where('createdAt', '>=', from).where('createdAt', '<', to).get(),
    promises().where('agentId', '==', agentId).where('createdAt', '>=', from).where('createdAt', '<', to).get(),
  ]);
  const collected = cols.docs.reduce((s, d) => s + (d.data().cashPaise || 0) + (d.data().onlinePaise || 0), 0);
  const ps = pr.docs.map((d) => d.data().status);
  const kept = ps.filter((s) => s === 'kept').length;
  const broken = ps.filter((s) => s === 'broken').length;
  const t = target.data();
  const pct = (a, b) => (b > 0 ? Math.round((a / b) * 100) : null);
  return {
    agentId, month, collectedPaise: collected, visits: vs.size,
    promises: { made: ps.length, kept, broken, open: ps.length - kept - broken },
    promiseKeptPct: pct(kept, kept + broken),
    target: t ? { collectionPaise: t.collectionPaise, visits: t.visits, collectionPct: pct(collected, t.collectionPaise), visitsPct: pct(vs.size, t.visits) } : null,
  };
}

// ── G10 conduct guidelines ──
const conductVersion = () => config.policy.conductVersion;
async function conduct(agentUid) {
  const a = await db().doc(`conduct_acks/${agentUid}`).get();
  return { version: conductVersion(), acknowledged: a.exists && a.data().version === conductVersion(), ackedAt: a.data()?.ackedAt?.toDate?.().toISOString() ?? null };
}
async function acknowledgeConduct(agentUid, raw) {
  const b = z.object({ version: z.string() }).strict().parse(raw);
  if (b.version !== conductVersion()) throw new AppError(409, 'CONDUCT_VERSION_MISMATCH', 'the guidelines changed; read the latest version');
  await db().runTransaction(async (tx) => {
    tx.set(db().doc(`conduct_acks/${agentUid}`), { agentId: agentUid, version: b.version, ackedAt: new Date() });
    audit(tx, { type: 'conduct_acknowledged', uid: agentUid, meta: { version: b.version } });
  });
  return conduct(agentUid);
}

module.exports = { logVisit, followUps, history, settlePromises, setTarget, performance, conduct, acknowledgeConduct, OUTCOMES };
