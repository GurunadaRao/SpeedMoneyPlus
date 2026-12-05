const { auth, db } = require('../config/firebase');
const config = require('../config');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { toMsg91Identifier } = require('../lib/validators');
const { assertStrongPassword } = require('../lib/passwordPolicy');
const proofs = require('./proof.service');
const { newCustomerId } = require('../loans/common');

const users = (uid) => db().doc(`users/${uid}`);
const session = (uid) => db().doc(`onboarding_sessions/${uid}`);
const REPLAY_WINDOW_MS = 15 * 60e3; // a register retry (dropped response) may re-collect its token this long

// ── phone OTP (purpose: register | reset) ───────────────────────────────────
// The account check runs BEFORE the SMS goes out: no OTP is wasted on a number that is already registered
// (register) or has no account (reset). One document read, so it adds ~20ms.
async function phoneStart(phone, purpose) {
  const idx = await db().doc(`phone_index/${phone}`).get();
  if (purpose === 'register' && idx.exists) throw new AppError(409, 'PHONE_IN_USE');
  if (purpose === 'reset' && !idx.exists) throw new AppError(404, 'USER_NOT_FOUND');
  return proofs.start({ type: 'phone', purpose, subject: phone, identifier: toMsg91Identifier(phone) });
}

async function phoneVerify(proofId, otp) {
  const p = await proofs.verify(proofId, otp, { type: 'phone' });
  return { phoneProof: proofId, purpose: p.purpose };
}

const phoneResend = (proofId, channel) => proofs.resend(proofId, { type: 'phone', channel });

// ── email OTP (sign-up only; tied to a verified phone proof so it cannot be used to spam arbitrary inboxes) ──
async function emailStart(phoneProof, email) {
  const [pSnap, idx, staff] = await Promise.all([
    proofs.ref(phoneProof).get(),
    db().doc(`email_index/${email}`).get(),
    auth().getUserByEmail(email).then(() => true, (e) => (e.code === 'auth/user-not-found' ? false : Promise.reject(e))),
  ]);
  proofs.assertUsable(pSnap, { type: 'phone', purpose: 'register' });
  if (idx.exists || staff) throw new AppError(409, 'EMAIL_IN_USE'); // staff/admin addresses live in Auth only
  return proofs.start({ type: 'email', purpose: 'register', subject: email, identifier: email, parent: phoneProof });
}

const emailResend = (proofId) => proofs.resend(proofId, { type: 'email' });

async function emailVerify(proofId, otp) {
  await proofs.verify(proofId, otp, { type: 'email' });
  return { emailProof: proofId };
}

// ── register ────────────────────────────────────────────────────────────────
// Both proofs verified → ONE call creates the whole account. Order is chosen so a failure at any point leaves nothing:
//   1. Firebase user (email + password + phone)  2. role claim (before any data)  3. one Firestore transaction.
// A failure after step 1 deletes the user again. The proofs are only spent by the transaction, so a failed attempt can retry.
async function register({ phoneProof, emailProof, password }) {
  assertStrongPassword(password);
  const [pSnap, eSnap] = await Promise.all([proofs.ref(phoneProof).get(), proofs.ref(emailProof).get()]);

  const replay = await replayOf(pSnap, eSnap);
  if (replay) return replay;

  const phoneP = proofs.assertUsable(pSnap, { type: 'phone', purpose: 'register' });
  const emailP = proofs.assertUsable(eSnap, { type: 'email', parent: phoneProof });
  const phone = phoneP.subject;
  const email = emailP.subject;

  let uid;
  try {
    ({ uid } = await auth().createUser({ uid: newCustomerId(), email, password, phoneNumber: phone, emailVerified: true }));
  } catch (e) {
    if (e.code === 'auth/email-already-exists') throw new AppError(409, 'EMAIL_IN_USE');
    if (e.code === 'auth/phone-number-already-exists') throw new AppError(409, 'PHONE_IN_USE');
    if (e.code === 'auth/invalid-password') throw new AppError(400, 'WEAK_PASSWORD');
    throw e;
  }

  try {
    await auth().setCustomUserClaims(uid, { role: 'customer' });
    await db().runTransaction(async (tx) => {
      const [pr, er, pIdx, eIdx] = await Promise.all([
        tx.get(proofs.ref(phoneProof)),
        tx.get(proofs.ref(emailProof)),
        tx.get(db().doc(`phone_index/${phone}`)),
        tx.get(db().doc(`email_index/${email}`)),
      ]);
      proofs.assertUsable(pr, { type: 'phone', purpose: 'register' });
      proofs.assertUsable(er, { type: 'email', parent: phoneProof });
      if (pIdx.exists) throw new AppError(409, 'PHONE_IN_USE');
      if (eIdx.exists) throw new AppError(409, 'EMAIL_IN_USE');

      const now = new Date();
      const expiresAt = new Date(now.getTime() + config.policy.abandonTtlDays * 864e5);
      proofs.markConsumed(tx, phoneProof, { registeredUid: uid });
      proofs.markConsumed(tx, emailProof, { registeredUid: uid });
      tx.set(pIdx.ref, { uid, createdAt: now });
      tx.set(eIdx.ref, { uid, createdAt: now });
      tx.set(users(uid), {
        uid, role: 'customer', accountStatus: 'onboarding', phone, email, emailVerified: true,
        firstName: null, lastName: null, dob: null, gender: null, address: null,
        biometricEnabled: false, onboardingCompletedAt: null,
        schemaVersion: 1, createdAt: now, updatedAt: now,
      });
      tx.set(session(uid), {
        uid, state: 'emailVerified', version: 1,
        phoneProofId: phoneProof, emailProofId: emailProof, phone, email,
        steps: { mobile: { completedAt: now }, email: { completedAt: now } },
        createdAt: now, updatedAt: now, completedAt: null, abandonedAt: null, expiresAt,
      });
      audit(tx, { type: 'customer_registered', uid, meta: { steps: ['mobile', 'email'], to: 'emailVerified' } });
    });
  } catch (e) {
    await auth().deleteUser(uid).catch(() => {}); // compensate: no orphan auth user
    throw e;
  }

  return { uid, customToken: await auth().createCustomToken(uid, { role: 'customer' }), state: 'emailVerified' };
}

// A client whose register response was lost retries with the same two proofs. They were spent by that very request, so
// hand back a fresh sign-in token for the account it created instead of a confusing "verification expired".
async function replayOf(pSnap, eSnap) {
  const p = pSnap.exists ? pSnap.data() : null;
  const e = eSnap.exists ? eSnap.data() : null;
  const uid = p?.registeredUid;
  if (!uid || !e || e.registeredUid !== uid || p.purpose !== 'register' || e.parent !== pSnap.id) return null;
  if (Date.now() - (p.consumedAt?.toMillis?.() ?? 0) > REPLAY_WINDOW_MS) return null;
  try {
    await auth().getUser(uid);
  } catch {
    return null;
  }
  const s = await session(uid).get();
  return { uid, customToken: await auth().createCustomToken(uid, { role: 'customer' }), state: s.exists ? s.data().state : 'completed', replayed: true };
}

// ── forgot password ─────────────────────────────────────────────────────────
// A verified 'reset' phone proof is the only credential. Old sessions are revoked, so a stolen device is signed out.
async function resetPassword({ phoneProof, newPassword }) {
  assertStrongPassword(newPassword);
  const pre = proofs.assertUsable(await proofs.ref(phoneProof).get(), { type: 'phone', purpose: 'reset' });
  const idx = await db().doc(`phone_index/${pre.subject}`).get();
  if (!idx.exists) throw new AppError(404, 'USER_NOT_FOUND');
  const uid = idx.data().uid;

  await auth().updateUser(uid, { password: newPassword });
  // The proof is spent in a transaction, so two concurrent submits cannot both succeed beyond the password they set.
  await db().runTransaction(async (tx) => {
    proofs.assertUsable(await tx.get(proofs.ref(phoneProof)), { type: 'phone', purpose: 'reset' });
    proofs.markConsumed(tx, phoneProof, { resetUid: uid });
    audit(tx, { type: 'password_reset', uid });
  });
  await auth().revokeRefreshTokens(uid);
  return { email: (await auth().getUser(uid)).email };
}

// "Skip & sign in" on forgot password: the verified reset code already proves the number, so it can sign the owner in
// without changing the password. Same single-use proof: it is either spent here or on a reset, never both.
async function signInWithResetProof({ phoneProof }) {
  const pre = proofs.assertUsable(await proofs.ref(phoneProof).get(), { type: 'phone', purpose: 'reset' });
  const idx = await db().doc(`phone_index/${pre.subject}`).get();
  if (!idx.exists) throw new AppError(404, 'USER_NOT_FOUND');
  const uid = idx.data().uid;
  const user = await auth().getUser(uid);
  if (user.disabled) throw new AppError(403, 'ACCOUNT_DISABLED');
  if (user.customClaims?.role !== 'customer') throw new AppError(403, 'FORBIDDEN'); // never sign a staff account in here

  await db().runTransaction(async (tx) => {
    proofs.assertUsable(await tx.get(proofs.ref(phoneProof)), { type: 'phone', purpose: 'reset' });
    proofs.markConsumed(tx, phoneProof, { loginUid: uid });
    audit(tx, { type: 'login_otp', uid });
  });
  return { customToken: await auth().createCustomToken(uid, { role: 'customer' }) };
}

module.exports = { phoneStart, phoneVerify, phoneResend, emailStart, emailVerify, emailResend, register, resetPassword, signInWithResetProof };
