const crypto = require('node:crypto');
const { z } = require('zod');
const { db } = require('../../config/firebase');
const config = require('../../config');
const { AppError } = require('../../errors');
const { audit } = require('../../lib/audit');
const { ser } = require('../../lib/serialize');
const { notifyCustomer, notifyAdmins } = require('../../lib/notify');
const policy = require('../profile.lock.policy');

const col = () => db().collection('profile_edit_requests');
const users = (uid) => db().doc(`users/${uid}`);
const lockDoc = (uid) => db().doc(`profile_edit_locks/${uid}`);
const { inDays } = require('../../lib/ttl');
// purgeAt = TTL field, set when a request reaches a terminal state (report §12: purge after 90d).
const purgeAt = (now) => inDays(config.policy.requestRetentionDays, now);
const sha = (s) => crypto.createHash('sha256').update(s).digest('hex');

const createSchema = z.object({
  requestedFields: z.array(z.enum(policy.EDITABLE_FIELDS)).min(1).transform((a) => [...new Set(a)]),
  reasonCategory: z.enum(policy.REASON_CATEGORIES),
});

// ── customer ────────────────────────────────────────────────────────────────

async function create(uid, body) {
  const reason = policy.validateReason(body?.reason);
  const { requestedFields, reasonCategory } = createSchema.parse(body);
  const now = new Date();

  return db().runTransaction(async (tx) => {
    const [u, l, pending] = await Promise.all([
      tx.get(users(uid)),
      tx.get(lockDoc(uid)),
      tx.get(col().where('uid', '==', uid).where('status', '==', 'pending').limit(1)),
    ]);
    if (!u.exists || !u.data().onboardingCompletedAt) throw new AppError(409, 'ONBOARDING_INCOMPLETE');
    const cooldownMs = l.exists ? policy.ms(l.data().cooldownUntil) : 0;
    if (cooldownMs > now.getTime()) {
      throw new AppError(429, 'REQUEST_COOLDOWN', undefined, { cooldownUntil: new Date(cooldownMs).toISOString() });
    }
    if (!pending.empty) throw new AppError(409, 'PENDING_REQUEST_EXISTS');

    const ref = col().doc();
    tx.create(ref, {
      requestId: ref.id, uid, requestedFields, reason, reasonCategory,
      status: 'pending', decidedBy: null, decidedAt: null, decisionNote: null, accessGrantedUntil: null,
      createdAt: now, updatedAt: now,
      expiresAt: new Date(now.getTime() + config.policy.staleRequestDays * 864e5),
      schemaVersion: 1,
    });
    audit(tx, { type: 'profile_edit_requested', uid, meta: { requestId: ref.id, reasonHash: sha(reason), reasonCategory, fields: requestedFields } });
    notifyAdmins(tx, { type: 'profile_edit_requested', requestId: ref.id, title: 'New profile edit request', body: `Category: ${reasonCategory}` });
    return { requestId: ref.id, status: 'pending' };
  });
}

async function listOwn(uid) {
  const snap = await col().where('uid', '==', uid).orderBy('createdAt', 'desc').limit(50).get();
  return { requests: snap.docs.map((d) => ser(d.data())) };
}

async function cancel(uid, id) {
  return db().runTransaction(async (tx) => {
    const snap = await tx.get(col().doc(id));
    if (!snap.exists || snap.data().uid !== uid) throw new AppError(404, 'REQUEST_NOT_FOUND');
    if (snap.data().status !== 'pending') throw new AppError(409, 'REQUEST_NOT_PENDING'); // decision #12
    const now = new Date();
    tx.update(snap.ref, { status: 'cancelled', updatedAt: now, purgeAt: purgeAt(now) });
    audit(tx, { type: 'profile_edit_cancelled', uid, meta: { requestId: id } });
    return { requestId: id, status: 'cancelled' };
  });
}

// ── admin ───────────────────────────────────────────────────────────────────

const listQuery = z.object({
  status: z.enum(policy.STATUSES).optional(),
  category: z.enum(policy.REASON_CATEGORIES).optional(),
  limit: z.coerce.number().int().min(1).max(100).default(50),
});

async function adminList(query) {
  const { status, category, limit } = listQuery.parse(query);
  let q = col();
  if (status) q = q.where('status', '==', status);
  if (category) q = q.where('reasonCategory', '==', category);
  const snap = await q.orderBy('createdAt', 'desc').limit(limit).get();
  return { requests: snap.docs.map((d) => ser(d.data())) };
}

async function approve(adminUid, id, body) {
  const now = new Date();
  const until = policy.validateGrantUntil(body?.accessGrantedUntil, now);
  const note = policy.validateNote(body?.decisionNote, { required: false });

  return db().runTransaction(async (tx) => {
    const snap = await tx.get(col().doc(id));
    if (!snap.exists) throw new AppError(404, 'REQUEST_NOT_FOUND');
    const r = snap.data();
    if (r.status !== 'pending') throw new AppError(409, 'REQUEST_NOT_PENDING');
    const l = await tx.get(lockDoc(r.uid));

    // One active grant per user (decision #11): the new grant supersedes the old one.
    const old = policy.activeGrantOf(l.exists ? l.data() : undefined, now.getTime());
    if (old) tx.update(col().doc(old.requestId), { status: 'expired', supersededBy: id, updatedAt: now, purgeAt: purgeAt(now) });

    tx.update(snap.ref, { status: 'approved', decidedBy: adminUid, decidedAt: now, decisionNote: note, accessGrantedUntil: until, updatedAt: now });
    tx.set(lockDoc(r.uid), { activeGrant: { requestId: id, fields: r.requestedFields, until } }, { merge: true });
    audit(tx, { type: 'profile_edit_approved', uid: r.uid, meta: { requestId: id, adminUid, decisionNoteHash: note ? sha(note) : null, until: until.toISOString() } });
    notifyCustomer(tx, r.uid, {
      type: 'profile_edit_approved', requestId: id, title: 'Profile edit approved',
      body: `You can edit the requested fields until ${until.toISOString()}.`,
    });
    return { requestId: id, status: 'approved', accessGrantedUntil: until.toISOString() };
  });
}

async function reject(adminUid, id, body) {
  const note = policy.validateNote(body?.decisionNote, { required: true });
  const now = new Date();

  return db().runTransaction(async (tx) => {
    const snap = await tx.get(col().doc(id));
    if (!snap.exists) throw new AppError(404, 'REQUEST_NOT_FOUND');
    const r = snap.data();
    if (r.status !== 'pending') throw new AppError(409, 'REQUEST_NOT_PENDING');

    const cooldownUntil = new Date(now.getTime() + config.policy.rejectCooldownDays * 864e5); // decision #13
    tx.update(snap.ref, { status: 'rejected', decidedBy: adminUid, decidedAt: now, decisionNote: note, updatedAt: now, purgeAt: purgeAt(now) });
    tx.set(lockDoc(r.uid), { cooldownUntil }, { merge: true });
    audit(tx, { type: 'profile_edit_rejected', uid: r.uid, meta: { requestId: id, adminUid, decisionNoteHash: sha(note) } });
    notifyCustomer(tx, r.uid, {
      type: 'profile_edit_rejected', requestId: id, title: 'Profile edit request rejected',
      body: 'Open the request in the app to see the reason.',
    });
    return { requestId: id, status: 'rejected' };
  });
}

module.exports = { create, listOwn, cancel, adminList, approve, reject };
