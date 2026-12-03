// OTP challenge + proof, one doc in auth_proofs/{prf_…}:
//   start()  → doc created (verified:false), OTP sent via MSG91
//   verify() → verified:true (client never sees reqId; subject is bound server-side)
//   consume  → inside the caller's transaction, single-use
// A proof is bound to a `purpose` ('register' | 'reset') and an email proof to its `parent` phone proof, so a code
// earned for one job can never be spent on another.
const crypto = require('node:crypto');
const { db, FieldValue } = require('../config/firebase');
const config = require('../config');
const { AppError } = require('../errors');
const { getOtpProvider } = require('../lib/msg91');

const { policy } = config;
const ref = (id) => db().collection('auth_proofs').doc(id);
const ms = (t) => (t && t.toMillis ? t.toMillis() : +t);

// Throws a generic INVALID_PROOF so callers can't probe why.
function assertUsable(snap, { type, purpose, parent, uid, requireVerified = true }) {
  const p = snap.exists ? snap.data() : null;
  const bad =
    !p ||
    p.type !== type ||
    (purpose && p.purpose !== purpose) ||
    (parent && p.parent !== parent) ||
    p.consumed ||
    ms(p.expiresAt) < Date.now() ||
    (requireVerified && !p.verified) ||
    (p.uid && p.uid !== uid);
  if (bad) throw new AppError(400, 'INVALID_PROOF');
  return p;
}

// Per-subject resend cooldown + hourly cap (SMS-pumping / cost guard).
async function throttle(type, subject) {
  const key = `${type}_${crypto.createHash('sha256').update(subject).digest('hex').slice(0, 32)}`;
  const r = db().collection('otp_throttle').doc(key);
  await db().runTransaction(async (tx) => {
    const s = await tx.get(r);
    const d = s.exists ? s.data() : {};
    const now = Date.now();
    const waitMs = d.lastSentAt ? policy.otpResendCooldownSec * 1000 - (now - ms(d.lastSentAt)) : 0;
    if (waitMs > 0) throw new AppError(429, 'OTP_COOLDOWN', undefined, { retryAfterSec: Math.ceil(waitMs / 1000) });
    const fresh = d.windowStart && now - ms(d.windowStart) < 3600e3;
    const count = fresh ? d.count : 0;
    // The 30s resend cooldown above stays (the app's countdown UI depends on it); only the hourly cap is
    // lifted for local manual testing (DEV_RELAX_LIMITS).
    const hourlyCap = config.devRelaxLimits ? 1000 : policy.otpMaxPerHour;
    if (count >= hourlyCap) throw new AppError(429, 'OTP_HOURLY_LIMIT');
    const windowStart = fresh ? ms(d.windowStart) : now;
    // expiresAt = TTL field: the throttle doc is useless once its hour window has passed.
    tx.set(r, { lastSentAt: new Date(now), windowStart: new Date(windowStart), count: count + 1, expiresAt: new Date(windowStart + 3600e3) });
  });
}

async function start({ type, purpose = null, subject, identifier, uid = null, parent = null }) { // purpose: null for flows that bind by uid (referral, e-sign)
  await throttle(type, subject);
  const { reqId } = await getOtpProvider().send(identifier);
  const id = `prf_${crypto.randomBytes(16).toString('hex')}`;
  const now = Date.now();
  await ref(id).create({
    type, purpose, subject, uid, parent, reqId,
    verified: false, consumed: false, attempts: 0,
    issuedAt: new Date(now),
    expiresAt: new Date(now + policy.proofTtlMin * 60e3),
  });
  return id;
}

async function verify(id, otp, { type, uid }) {
  const p = await db().runTransaction(async (tx) => {
    const s = await tx.get(ref(id));
    const d = assertUsable(s, { type, uid, requireVerified: false });
    if (d.verified) return d; // idempotent re-verify
    if (d.attempts >= policy.otpMaxAttempts) throw new AppError(429, 'OTP_ATTEMPTS_EXCEEDED');
    tx.update(ref(id), { attempts: d.attempts + 1 });
    return d;
  });
  if (p.verified) return p;
  if (!(await getOtpProvider().verify(p.reqId, otp))) throw new AppError(400, 'OTP_INVALID');
  const now = Date.now();
  // Fresh TTL window to complete register / reset after verifying.
  await ref(id).update({ verified: true, verifiedAt: new Date(now), expiresAt: new Date(now + policy.proofTtlMin * 60e3) });
  return p;
}

// Re-send the OTP of a not-yet-verified challenge via MSG91 retryOtp (same reqId, same proofId).
// Shares the start() throttle; attempts are NOT reset, so resending can't be used to brute-force.
async function resend(id, { type, uid, channel }) {
  const p = assertUsable(await ref(id).get(), { type, uid, requireVerified: false });
  if (p.verified) throw new AppError(409, 'ALREADY_VERIFIED');
  await throttle(type, p.subject);
  await getOtpProvider().retry(p.reqId, channel);
  await ref(id).update({ expiresAt: new Date(Date.now() + policy.proofTtlMin * 60e3), resendCount: FieldValue.increment(1) });
}

// `extra` lets the caller stamp who the proof was spent on (register records `registeredUid` for safe retries).
const markConsumed = (tx, id, extra = {}) => tx.update(ref(id), { consumed: true, consumedAt: new Date(), ...extra });

module.exports = { ref, start, verify, resend, assertUsable, markConsumed };
