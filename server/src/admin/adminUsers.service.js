// Staff actions on a customer account (Phase 3 M1). Every action needs a reason, is guarded, and writes one audit
// event. Financial records (loans, schedules, payments, KYC tokens) are never deleted here: they are kept
// permanently (decision D-D). Erasure removes the person's profile and their ability to sign in.
//   suspend    accountStatus → 'suspended' (previous status kept in statusBeforeSuspension). The customer can still
//              read their data and pay instalments; every other write is refused (middleware/accountGuard.js).
//   reactivate restores statusBeforeSuspension.
//   erase      only with no open loan, and only with confirm: "DELETE": profile fields cleared, sign-in deleted,
//              phone/email released for re-use, device bindings and pending profile-edit requests deleted.
const { z } = require('zod');
const { db, auth } = require('../config/firebase');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { notifyCustomer } = require('../lib/notify');

const UID = /^[A-Za-z0-9_-]{6,128}$/;
const reason = z.string().trim().min(5).max(500);
const accessSchema = z.object({ action: z.enum(['suspend', 'reactivate']), reason }).strict();
const eraseSchema = z.object({ reason, confirm: z.literal('DELETE') }).strict();

const userRef = (uid) => db().doc(`users/${uid}`);

function customerUid(uid) {
  if (typeof uid !== 'string' || !UID.test(uid)) throw new AppError(404, 'NOT_FOUND');
  return uid;
}

const customerOf = (snap) => {
  if (!snap.exists || snap.data().role !== 'customer') throw new AppError(404, 'NOT_FOUND');
  return snap.data();
};

async function setAccess(adminId, rawUid, raw) {
  const uid = customerUid(rawUid);
  const b = accessSchema.parse(raw);
  return db().runTransaction(async (tx) => {
    const user = customerOf(await tx.get(userRef(uid)));
    const now = new Date();
    if (user.accountStatus === 'erased') throw new AppError(409, 'ACCOUNT_ERASED');
    if (b.action === 'suspend') {
      if (user.accountStatus === 'suspended') return { uid, accountStatus: 'suspended' }; // idempotent
      tx.update(userRef(uid), { accountStatus: 'suspended', statusBeforeSuspension: user.accountStatus, suspendedAt: now, suspendedBy: adminId, updatedAt: now });
      notifyCustomer(tx, uid, { type: 'account_suspended', requestId: uid, title: 'Account on hold', body: 'Your account has been put on hold. You can still view your loans and pay instalments.' });
      audit(tx, { type: 'account_suspended', uid: adminId, meta: { customerUid: uid, reason: b.reason } });
      return { uid, accountStatus: 'suspended' };
    }
    if (user.accountStatus !== 'suspended') return { uid, accountStatus: user.accountStatus }; // idempotent
    const restored = user.statusBeforeSuspension || 'active';
    tx.update(userRef(uid), { accountStatus: restored, statusBeforeSuspension: null, suspendedAt: null, suspendedBy: null, updatedAt: now });
    notifyCustomer(tx, uid, { type: 'account_reactivated', requestId: uid, title: 'Account active again', body: 'Your account is active again.' });
    audit(tx, { type: 'account_reactivated', uid: adminId, meta: { customerUid: uid, reason: b.reason } });
    return { uid, accountStatus: restored };
  });
}

const PROFILE_FIELDS = ['phone', 'email', 'firstName', 'lastName', 'dob', 'gender', 'address', 'photoUrl'];
const openLoan = (lending) => lending.exists && lending.data().activeLoanId;

async function erase(adminId, rawUid, raw) {
  const uid = customerUid(rawUid);
  const b = eraseSchema.parse(raw);
  const [userSnap, lending] = await Promise.all([userRef(uid).get(), db().doc(`lending_profiles/${uid}`).get()]);
  if (customerOf(userSnap).accountStatus === 'erased') return { uid, accountStatus: 'erased' }; // idempotent
  if (openLoan(lending)) throw new AppError(409, 'OPEN_LOAN_EXISTS');

  // Sign-in goes first: if anything below fails, a retry finds the auth user already gone and simply continues.
  await auth().deleteUser(uid).catch((e) => { if (e?.code !== 'auth/user-not-found') throw e; });

  const [devices, requests, pushTokens] = await Promise.all([
    db().collection(`device_bindings/${uid}/devices`).get(),
    db().collection('profile_edit_requests').where('uid', '==', uid).get(),
    db().collection(`users/${uid}/fcm_tokens`).get(),
  ]);
  await db().runTransaction(async (tx) => {
    const [snap, lp] = await Promise.all([tx.get(userRef(uid)), tx.get(db().doc(`lending_profiles/${uid}`))]);
    const u = customerOf(snap);
    if (u.accountStatus === 'erased') return;
    if (openLoan(lp)) throw new AppError(409, 'OPEN_LOAN_EXISTS'); // re-checked inside the transaction
    const now = new Date();
    if (u.phone) tx.delete(db().doc(`phone_index/${u.phone}`));
    if (u.email) tx.delete(db().doc(`email_index/${u.email}`));
    tx.delete(db().doc(`onboarding_sessions/${uid}`));
    tx.delete(db().doc(`profile_edit_locks/${uid}`));
    devices.docs.forEach((d) => tx.delete(d.ref));
    pushTokens.docs.forEach((d) => tx.delete(d.ref)); // no more pushes to an erased person
    requests.docs.forEach((d) => tx.delete(d.ref)); // proposed profile changes are personal data too
    tx.update(userRef(uid), {
      ...Object.fromEntries(PROFILE_FIELDS.map((f) => [f, null])),
      accountStatus: 'erased', erasedAt: now, erasedBy: adminId, biometricEnabled: false, updatedAt: now,
    });
    audit(tx, { type: 'user_erased', uid: adminId, meta: { customerUid: uid, reason: b.reason } });
  });
  return { uid, accountStatus: 'erased' };
}

module.exports = { setAccess, erase };
