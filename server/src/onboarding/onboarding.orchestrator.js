const { db } = require('../config/firebase');
const config = require('../config');
const { inDays } = require('../lib/ttl');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const idempotency = require('../lib/idempotency');
const sm = require('./onboarding.stateMachine');
const steps = require('./steps');

const session = (uid) => db().doc(`onboarding_sessions/${uid}`);

// One step = one Firestore transaction: guard → step.apply → session transition + audit (+ idempotency record).
async function run(uid, name, rawPayload, idemKey) {
  const step = steps[name];
  const payload = step.schema.parse(rawPayload ?? {});

  return db().runTransaction(async (tx) => {
    const idem = await idempotency.begin(tx, uid, idemKey, rawPayload);
    if (idem.replay !== undefined) return idem.replay;
    const sSnap = await tx.get(session(uid));
    if (!sSnap.exists) throw new AppError(404, 'ONBOARDING_NOT_FOUND');

    const s = sSnap.data();
    const to = sm.next(s.state, name);
    if (!to) throw new AppError(409, 'ONBOARDING_OUT_OF_ORDER');

    const now = new Date();
    // apply(): reads first, then writes (Firestore txn rule). Orchestrator writes only after it returns.
    const out = (await step.apply({ tx, uid, session: s, now }, payload)) || {};

    tx.update(session(uid), {
      state: to,
      version: s.version + 1,
      updatedAt: now,
      [`steps.${name}`]: { completedAt: now, ...(out.stepData || {}) },
      // expiresAt:null takes completed sessions out of the abandon-TTL query
      // purgeAt = TTL field: the session doc is deleted after the retention window
      ...(to === 'completed' ? { completedAt: now, expiresAt: null, purgeAt: inDays(config.policy.sessionRetentionDays, now) } : {}),
      ...(out.sessionPatch || {}),
    });
    audit(tx, { type: to === 'completed' ? 'onboarding_finalized' : 'onboarding_step_completed', uid, meta: { step: name, from: s.state, to } });

    const response = { state: to, ...(out.response || {}) };
    idempotency.finish(tx, idem, uid, response, now);
    return response;
  });
}

const iso = (t) => (t && t.toDate ? t.toDate().toISOString() : t ?? null);

async function getState(uid) {
  const snap = await session(uid).get();
  if (!snap.exists) {
    // Completed sessions are TTL-purged; the user doc is the durable proof of completion.
    const u = await db().doc(`users/${uid}`).get();
    if (u.exists && u.data().onboardingCompletedAt) return { state: 'completed', steps: {} };
    throw new AppError(404, 'ONBOARDING_NOT_FOUND');
  }
  const s = snap.data();
  return {
    state: s.state,
    version: s.version,
    phone: s.phone,
    email: s.email,
    steps: Object.fromEntries(Object.entries(s.steps || {}).map(([k, v]) => [k, { ...v, completedAt: iso(v.completedAt) }])),
    expiresAt: iso(s.expiresAt),
  };
}

module.exports = { run, getState };
