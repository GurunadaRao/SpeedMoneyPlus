// Referral at apply time (required unless policy.referralRequired is off): the customer enters a referrer's mobile number; an OTP goes to that number and the
// customer types it in (so the referrer has consented). Verified before the loan is submitted, then attached to it.
//   referrals/{ref_…} = { referralId, referredUid, name (the referrer's name as the customer typed it), phoneToken (encrypted), phoneMasked, status: pending|verified|attached, proofId, resendCount,
//     verifiedAt, proofHash, referredLoanId, expireAt (TTL, cleared on attach), createdAt, updatedAt }
// The OTP proof itself is short-lived (auth_proofs TTL); `proofHash` + `verifiedAt` are what is kept for audit.
const { z } = require('zod');
const { db } = require('../config/firebase');
const config = require('../config');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { phone, otp, personName, toMsg91Identifier } = require('../lib/validators');
const proofs = require('../auth/proof.service');
const { newId, sha256 } = require('./common');
const { getPii } = require('../security/pii');
const { maskPhone } = require('../security/mask');

const TYPE = 'referral';
const col = () => db().collection('referrals');
const phoneContext = (referralId) => `referrals/${referralId}#phone`;
// The referrer's full number, for the server's own checks and audited staff/agent views. Never stored in clear.
const referralPhone = (r) => (r?.phoneToken ? getPii().decrypt(r.phoneToken, phoneContext(r.referralId)) : null);

const startBody = z.object({ phone, name: personName }).strict();
const verifyBody = z.object({ referralId: z.string().regex(/^ref_[a-f0-9]{24}$/), otp }).strict();
const resendBody = z.object({ referralId: z.string().regex(/^ref_[a-f0-9]{24}$/) }).strict();

// Not found and "someone else's" look identical (404), so referral ids cannot be probed.
async function owned(uid, referralId, reader = null) {
  const s = await (reader ? reader.get(col().doc(referralId)) : col().doc(referralId).get());
  if (!s.exists || s.data().referredUid !== uid) throw new AppError(404, 'NOT_FOUND');
  return s;
}

async function start(uid, raw) {
  const { phone: referrerPhone, name } = startBody.parse(raw);
  const me = await db().doc(`users/${uid}`).get();
  if (!me.exists || !me.data().onboardingCompletedAt) throw new AppError(403, 'ONBOARDING_INCOMPLETE');
  if (me.data().phone === referrerPhone) throw new AppError(422, 'INVALID_REFERRAL_PHONE');

  // Per-customer cap: referral OTPs go to third parties, so cost/spam is bounded per applicant as well as per number.
  const since = new Date(Date.now() - 864e5);
  const recent = await col().where('referredUid', '==', uid).where('createdAt', '>', since).count().get();
  if (recent.data().count >= config.policy.referralStartsPerDay) throw new AppError(429, 'REFERRAL_LIMIT');

  const proofId = await proofs.start({ type: TYPE, subject: referrerPhone, identifier: toMsg91Identifier(referrerPhone), uid });
  const now = new Date();
  const referralId = newId('ref');
  await col().doc(referralId).create({
    referralId, referredUid: uid, name, phoneToken: getPii().encrypt(referrerPhone, phoneContext(referralId)), phoneMasked: maskPhone(referrerPhone), status: 'pending', proofId, resendCount: 0,
    verifiedAt: null, proofHash: null, referredLoanId: null, createdAt: now, updatedAt: now,
    expireAt: new Date(now.getTime() + config.policy.referralUnattachedTtlHours * 3600e3), // TTL: unattached referrals are purged
  });
  return { referralId };
}

async function verify(uid, raw) {
  const { referralId, otp: code } = verifyBody.parse(raw);
  const s = await owned(uid, referralId);
  const r = s.data();
  if (r.status === 'attached') throw new AppError(409, 'REFERRAL_ALREADY_USED');
  if (r.status === 'verified') return { referralId, verified: true }; // idempotent
  await proofs.verify(r.proofId, code, { type: TYPE, uid });
  await db().runTransaction(async (tx) => {
    const cur = (await tx.get(col().doc(referralId))).data();
    if (cur.status !== 'pending') return;
    const now = new Date();
    tx.update(col().doc(referralId), { status: 'verified', verifiedAt: now, proofHash: sha256(r.proofId), updatedAt: now });
    proofs.markConsumed(tx, r.proofId);
    audit(tx, { type: 'referral_verified', uid, meta: { referralId } }); // no phone number in the audit trail
  });
  return { referralId, verified: true };
}

async function resend(uid, raw) {
  const { referralId } = resendBody.parse(raw);
  const r = (await owned(uid, referralId)).data();
  if (r.status !== 'pending') throw new AppError(409, 'REFERRAL_NOT_PENDING');
  if (r.resendCount >= config.policy.referralMaxResends) throw new AppError(429, 'REFERRAL_RESEND_LIMIT');
  await proofs.resend(r.proofId, { type: TYPE, uid, channel: 'sms' });
  await col().doc(referralId).update({ resendCount: r.resendCount + 1, updatedAt: new Date() });
  return { ok: true };
}

// Used inside the apply transaction (reads only — the caller writes the link). Returns the referral data or throws.
async function readForAttach(tx, uid, referralId, { applicantPhone, nomineePhone }) {
  const s = await owned(uid, referralId, tx);
  const r = s.data();
  const freshMs = config.policy.referralVerifiedValidMin * 60e3;
  if (r.status !== 'verified' || !r.verifiedAt || Date.now() - r.verifiedAt.toMillis() > freshMs) throw new AppError(422, 'REFERRAL_NOT_VERIFIED');
  const phone = referralPhone(r);
  if (phone === applicantPhone || phone === nomineePhone) throw new AppError(422, 'INVALID_REFERRAL_PHONE');
  return r;
}

const attach = (tx, referralId, loanId, now) =>
  tx.update(col().doc(referralId), { status: 'attached', referredLoanId: loanId, expireAt: null, rewardState: 'open', updatedAt: now });

module.exports = { start, verify, resend, readForAttach, attach, referralPhone, col };
