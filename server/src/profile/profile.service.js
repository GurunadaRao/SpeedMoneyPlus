const { isDeepStrictEqual } = require('node:util');
const { z } = require('zod');
const { db } = require('../config/firebase');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { ser } = require('../lib/serialize');
const policy = require('./profile.lock.policy');
const profileStep = require('../onboarding/steps/profile.step');
const addressStep = require('../onboarding/steps/address.step');

const users = (uid) => db().doc(`users/${uid}`);
const lockDoc = (uid) => db().doc(`profile_edit_locks/${uid}`);

// Same field rules as onboarding; every field optional, unknown keys rejected.
const patchSchema = profileStep.schema.extend({ address: addressStep.schema }).partial().strict();

const PUBLIC = ['uid', 'phone', 'email', 'firstName', 'lastName', 'dob', 'gender', 'address', 'biometricEnabled', 'accountStatus', 'onboardingCompletedAt'];

async function getProfile(uid) {
  const [u, l] = await Promise.all([users(uid).get(), lockDoc(uid).get()]);
  if (!u.exists) throw new AppError(404, 'USER_NOT_FOUND');
  const user = u.data();
  const lock = l.exists ? l.data() : {};
  const grant = policy.activeGrantOf(lock);
  const cooldownMs = policy.ms(lock.cooldownUntil);
  return ser({
    profile: Object.fromEntries(PUBLIC.map((k) => [k, user[k] ?? null])),
    lock: {
      locked: !!user.onboardingCompletedAt && !grant,
      activeGrant: grant,
      cooldownUntil: cooldownMs > Date.now() ? lock.cooldownUntil : null,
    },
  });
}

async function patchProfile(uid, body) {
  const keys = Object.keys(body || {});
  if (!keys.length) throw new AppError(400, 'NO_FIELDS');
  // Cheap pre-check: never-editable fields (phone, email, role, …) → 403 before value validation.
  if (keys.some((k) => !policy.EDITABLE_FIELDS.includes(k))) throw new AppError(403, 'FIELD_NOT_GRANTED');
  const data = patchSchema.parse(body);

  // Guard + write share one transaction so a grant can't expire between check and write.
  return db().runTransaction(async (tx) => {
    const [u, l] = await Promise.all([tx.get(users(uid)), tx.get(lockDoc(uid))]);
    if (!u.exists) throw new AppError(404, 'USER_NOT_FOUND');
    policy.assertCanEdit({ user: u.data(), lock: l.exists ? l.data() : undefined, fields: keys });

    const changed = Object.keys(data).filter((k) => !isDeepStrictEqual(data[k], u.data()[k]));
    if (changed.length) {
      tx.update(users(uid), { ...Object.fromEntries(changed.map((k) => [k, data[k]])), updatedAt: new Date() });
      // Field names only — values are PII and live in users/{uid}.
      audit(tx, { type: 'profile_edited', uid, meta: { fields: changed } });
    }
    return { updated: changed };
  });
}

module.exports = { getProfile, patchProfile, patchSchema };
