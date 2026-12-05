// Staff actions on a customer account (Phase 3 M1). Every action needs a reason, is guarded, and writes one audit
// event. Financial records (loans, schedules, payments, KYC tokens) are never deleted here: they are kept
// permanently (decision D-D). Erasure removes the person's profile and their ability to sign in.
//   suspend    accountStatus → 'suspended' (previous status kept in statusBeforeSuspension). The customer can still
//              read their data and pay instalments; every other write is refused (middleware/accountGuard.js).
//   reactivate restores statusBeforeSuspension.
//   archive    only with confirm: "ARCHIVE"; refused while a loan is open unless force: true (see archive below). Nothing about
//              the person is deleted: the profile, loans, KYC and history stay, listed under the Archived filter. What goes is
//              the ability to sign in (the Firebase user is deleted) and push delivery. The phone and email are released, so
//              registering again creates a NEW customer (new ID); the archived record stays separate (owner's decision, 2026-12-05).
//   'erased'   legacy status from before archiving existed: those profiles were cleared. Still recognised everywhere.
const { z } = require('zod');
const { db, auth } = require('../config/firebase');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { notifyCustomer } = require('../lib/notify');
const { bump } = require('../lib/versioned');
const lending = require('../loans/lending');
const { fsm, terminalFields } = require('../loans/loan.fsm');
const { timeline } = require('../loans/common');

const UID = /^[A-Za-z0-9_-]{6,128}$/;
const reason = z.string().trim().min(5).max(500);
const accessSchema = z.object({ action: z.enum(['suspend', 'reactivate']), reason }).strict();
const archiveSchema = z.object({ reason, confirm: z.literal('ARCHIVE'), force: z.boolean().optional() }).strict();

const userRef = (uid) => db().doc(`users/${uid}`);
// Closed accounts: no sign-in, no staff status changes. 'erased' = legacy (profile cleared).
const CLOSED = { archived: 'ACCOUNT_ARCHIVED', erased: 'ACCOUNT_ERASED' };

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
    if (CLOSED[user.accountStatus]) throw new AppError(409, CLOSED[user.accountStatus]);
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

const openLoan = (lending) => lending.exists && lending.data().activeLoanId;

async function archive(adminId, rawUid, raw) {
  const uid = customerUid(rawUid);
  const b = archiveSchema.parse(raw);
  const [userSnap, lendingSnap] = await Promise.all([userRef(uid).get(), db().doc(`lending_profiles/${uid}`).get()]);
  const status = customerOf(userSnap).accountStatus;
  if (CLOSED[status]) return { uid, accountStatus: status }; // idempotent (legacy 'erased' accounts stay as they are)
  if (openLoan(lendingSnap) && !b.force) throw new AppError(409, 'OPEN_LOAN_EXISTS');

  // Sign-in goes first: if anything below fails, a retry finds the auth user already gone and simply continues.
  await auth().deleteUser(uid).catch((e) => { if (e?.code !== 'auth/user-not-found') throw e; });

  const [requests, pushTokens] = await Promise.all([
    db().collection('profile_edit_requests').where('uid', '==', uid).where('status', '==', 'pending').get(),
    db().collection(`users/${uid}/fcm_tokens`).get(),
  ]);
  await db().runTransaction(async (tx) => {
    const [snap, lp] = await Promise.all([tx.get(userRef(uid)), lending.read(tx, uid)]);
    const u = customerOf(snap);
    if (CLOSED[u.accountStatus]) return;
    // Force archive with an open loan (re-checked inside the transaction): an application not yet paid out is cancelled
    // first (as if the customer had cancelled it); a loan paid out, or with its payout started, is kept as it is, dues
    // and all. Nothing is deleted either way.
    let loanAction = null;
    const loanSnap = lp.activeLoanId ? await tx.get(db().doc(`loans/${lp.activeLoanId}`)) : null;
    if (loanSnap) {
      if (!b.force) throw new AppError(409, 'OPEN_LOAN_EXISTS');
      const loan = loanSnap.data();
      loanAction = loan && ['UNDER_REVIEW', 'APPROVED'].includes(loan.status) && !loan.disbursement?.startedBy ? 'cancelled' : 'kept';
    }
    const now = new Date();
    if (loanAction === 'cancelled') {
      const loan = loanSnap.data();
      bump(tx, loanSnap.ref, loan, { status: fsm.assert(loan.status, 'cancel'), cancelledAt: now, cancelledBy: adminId, ...terminalFields(now) });
      lending.release(tx, lp, { now });
      timeline(tx, loan.loanId, 'cancelled', 'Application cancelled', now);
      audit(tx, { type: 'loan_cancelled', uid: adminId, meta: { loanId: loan.loanId, from: loan.status, reason: 'customer archived (force archive)' } });
    }
    // Free the phone and email so the person can register again (as a new customer). The profile keeps both values.
    if (u.phone) tx.delete(db().doc(`phone_index/${u.phone}`));
    if (u.email) tx.delete(db().doc(`email_index/${u.email}`));
    // Workflow state only: the onboarding session would otherwise be flipped to 'abandoned' by the abandon job.
    tx.delete(db().doc(`onboarding_sessions/${uid}`));
    tx.delete(db().doc(`profile_edit_locks/${uid}`));
    pushTokens.docs.forEach((d) => tx.delete(d.ref)); // no more pushes to an archived person
    requests.docs.forEach((d) => tx.update(d.ref, { status: 'cancelled', cancelledBy: 'archive', updatedAt: now })); // kept, out of the review queue
    tx.update(userRef(uid), {
      accountStatus: 'archived', statusBeforeArchive: u.accountStatus ?? null, archivedAt: now, archivedBy: adminId, archiveReason: b.reason,
      biometricEnabled: false, updatedAt: now,
    });
    audit(tx, { type: 'user_archived', uid: adminId, meta: { customerUid: uid, reason: b.reason, ...(loanSnap ? { force: true, loanId: lp.activeLoanId, loanAction } : {}) } });
  });
  return { uid, accountStatus: 'archived' };
}

module.exports = { setAccess, archive };
