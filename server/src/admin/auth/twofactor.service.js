// Admin two-factor authentication (A6): TOTP (authenticator app) with one-time recovery codes.
//   admin_2fa/{adminId}            = { secretToken (PII-encrypted), enabled, lastStep, recoveryHashes[], createdAt, enrolledAt }
//   admin_2fa_challenges/{sha(t)}  = { adminId, expiresAt, attempts }     issued after the password step when 2FA is on
// Sign-in with 2FA: POST /login -> { twoFactorRequired, challengeToken } -> POST /2fa/verify { challengeToken, code | recoveryCode }.
// A code is accepted once (lastStep) and a challenge dies after 5 wrong tries or 5 minutes.
const crypto = require('node:crypto');
const { z } = require('zod');
const { db, auth } = require('../../config/firebase');
const { AppError } = require('../../errors');
const { audit } = require('../../lib/audit');
const { getPii } = require('../../security/pii');
const totp = require('./totp');

const ISSUER = 'SpeedMoney Admin';
const CHALLENGE_TTL_MS = 5 * 60_000;
const MAX_ATTEMPTS = 5;
const RECOVERY_CODES = 8;

const doc = (id) => db().doc(`admin_2fa/${id}`);
const sha = (s) => crypto.createHash('sha256').update(s).digest('hex');
const ctx = (id) => `admin_2fa/${id}#totp`;
const recoveryHash = (c) => sha(`recovery:${c.toUpperCase().replace(/[^A-Z0-9]/g, '')}`);
const newRecoveryCode = () => { const s = totp.base32Encode(crypto.randomBytes(7)).slice(0, 10); return `${s.slice(0, 5)}-${s.slice(5)}`; };

const factor = z.object({ code: z.string().regex(/^\d{6}$/).optional(), recoveryCode: z.string().trim().min(8).max(20).optional() })
  .strict().refine((b) => !!b.code !== !!b.recoveryCode, { message: 'send a code or a recovery code' });
const codeOnly = z.object({ code: z.string().regex(/^\d{6}$/) }).strict();
const challengeBody = z.object({ challengeToken: z.string().regex(/^[a-f0-9]{64}$/), code: z.string().optional(), recoveryCode: z.string().optional() }).strict();

// Checks one factor against a stored record. Returns the fields to update on success, or null.
function checkFactor(rec, input, id, now) {
  if (input.code) {
    const step = totp.verify(getPii().decrypt(rec.secretToken, ctx(id)), input.code, now, { afterStep: rec.lastStep ?? -1 });
    return step === null ? null : { lastStep: step };
  }
  const h = recoveryHash(input.recoveryCode);
  return (rec.recoveryHashes || []).includes(h) ? { recoveryHashes: rec.recoveryHashes.filter((x) => x !== h) } : null;
}

async function isEnabled(adminId) { return (await doc(adminId).get()).data()?.enabled === true; }

async function status(adminId) {
  const d = (await doc(adminId).get()).data();
  return { enabled: d?.enabled === true, recoveryCodesLeft: d?.enabled ? (d.recoveryHashes || []).length : 0 };
}

async function setup(adminId, email) {
  const secret = totp.newSecret();
  await db().runTransaction(async (tx) => {
    const s = await tx.get(doc(adminId));
    if (s.data()?.enabled) throw new AppError(409, 'TWO_FACTOR_ALREADY_ENABLED');
    tx.set(doc(adminId), { secretToken: getPii().encrypt(secret, ctx(adminId)), enabled: false, lastStep: -1, recoveryHashes: [], createdAt: new Date() });
  });
  return { secret, otpauthUri: totp.otpauthUri({ secret, account: email, issuer: ISSUER }) }; // shown once
}

async function enable(adminId, raw) {
  const { code } = codeOnly.parse(raw);
  const codes = Array.from({ length: RECOVERY_CODES }, newRecoveryCode);
  await db().runTransaction(async (tx) => {
    const s = await tx.get(doc(adminId));
    const rec = s.data();
    if (!rec) throw new AppError(409, 'TWO_FACTOR_NOT_SET_UP');
    if (rec.enabled) throw new AppError(409, 'TWO_FACTOR_ALREADY_ENABLED');
    const upd = checkFactor(rec, { code }, adminId, Date.now());
    if (!upd) throw new AppError(401, 'INVALID_CODE');
    tx.update(s.ref, { ...upd, enabled: true, recoveryHashes: codes.map(recoveryHash), enrolledAt: new Date() });
    audit(tx, { type: 'admin_2fa_enabled', uid: adminId, meta: {} });
  });
  return { enabled: true, recoveryCodes: codes }; // shown once
}

async function disable(adminId, raw) {
  const input = factor.parse(raw);
  await db().runTransaction(async (tx) => {
    const s = await tx.get(doc(adminId));
    if (!s.data()?.enabled) throw new AppError(409, 'TWO_FACTOR_NOT_ENABLED');
    if (!checkFactor(s.data(), input, adminId, Date.now())) throw new AppError(401, 'INVALID_CODE');
    tx.delete(s.ref);
    audit(tx, { type: 'admin_2fa_disabled', uid: adminId, meta: {} });
  });
  return { enabled: false };
}

// A super_admin clears a colleague's 2FA after they lose the device and recovery codes. The target's sessions end.
async function reset(actorId, targetId, raw) {
  const { reason } = z.object({ reason: z.string().trim().min(5).max(300) }).strict().parse(raw);
  if (actorId === targetId) throw new AppError(409, 'CANNOT_RESET_OWN');
  await db().runTransaction(async (tx) => {
    const [admin, s] = await Promise.all([tx.get(db().doc(`admins/${targetId}`)), tx.get(doc(targetId))]);
    if (!admin.exists) throw new AppError(404, 'NOT_FOUND');
    if (!s.exists) throw new AppError(409, 'TWO_FACTOR_NOT_ENABLED');
    tx.delete(s.ref);
    audit(tx, { type: 'admin_2fa_reset', uid: actorId, meta: { adminId: targetId, reason } });
  });
  await auth().revokeRefreshTokens(targetId);
  return { reset: true };
}

async function challenge(adminId) {
  const token = crypto.randomBytes(32).toString('hex');
  await db().doc(`admin_2fa_challenges/${sha(token)}`).set({ adminId, expiresAt: new Date(Date.now() + CHALLENGE_TTL_MS), attempts: 0 });
  return token;
}

// Returns the adminId when the second factor is right. Wrong tries are counted even though the request fails.
async function verifyChallenge(raw) {
  const b = challengeBody.parse(raw);
  const input = factor.parse({ ...(b.code ? { code: b.code } : {}), ...(b.recoveryCode ? { recoveryCode: b.recoveryCode } : {}) });
  const ref = db().doc(`admin_2fa_challenges/${sha(b.challengeToken)}`);
  const out = await db().runTransaction(async (tx) => {
    const c = await tx.get(ref);
    const ch = c.data();
    if (!ch || ch.expiresAt.toMillis() < Date.now() || ch.attempts >= MAX_ATTEMPTS) return { fail: 'INVALID_CHALLENGE' };
    const s = await tx.get(doc(ch.adminId));
    const upd = s.data()?.enabled ? checkFactor(s.data(), input, ch.adminId, Date.now()) : null;
    if (!upd) {
      tx.update(ref, { attempts: ch.attempts + 1 });
      audit(tx, { type: 'admin_2fa_failed', uid: ch.adminId, meta: { attempts: ch.attempts + 1 } });
      return { fail: 'INVALID_CODE' };
    }
    tx.update(s.ref, upd);
    tx.delete(ref);
    return { adminId: ch.adminId };
  });
  if (out.fail) throw new AppError(401, out.fail);
  return out.adminId;
}

module.exports = { isEnabled, status, setup, enable, disable, reset, challenge, verifyChallenge };
