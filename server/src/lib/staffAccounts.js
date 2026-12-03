// Password-based staff accounts (admins and field agents share the same storage shape and lockout rules).
//   {profiles}/{id}      profile, no secrets
//   {credentials}/{id}   password hash + lockout counters (server-only, never returned by any API)
//   {emailIndex}/{email} uniqueness key → id
// Audit event types: `${kind}_created`, `${kind}_login_failed`, `${kind}_locked`, `${kind}_login_succeeded`, `${kind}_logout`,
// `${kind}_password_set`.
const crypto = require('node:crypto');
const { db, FieldValue } = require('../config/firebase');
const { AppError } = require('../errors');
const { audit } = require('./audit');

function createStaffAccounts({ kind, profiles, credentials, emailIndex, idField, idPrefix }) {
  const profileRef = (id) => db().doc(`${profiles}/${id}`);
  const credRef = (id) => db().doc(`${credentials}/${id}`);
  const indexRef = (emailLower) => db().doc(`${emailIndex}/${emailLower}`);

  async function findByEmail(emailLower) {
    const idx = await indexRef(emailLower).get();
    if (!idx.exists) return null;
    const id = idx.data()[idField];
    const [p, c] = await Promise.all([profileRef(id).get(), credRef(id).get()]);
    if (!p.exists || !c.exists) return null;
    return { account: p.data(), credentials: c.data() };
  }

  async function get(id) {
    const s = await profileRef(id).get();
    return s.exists ? s.data() : null;
  }

  // One transaction: profile + credentials + email index, so a duplicate email can never half-create an account.
  async function create({ email, passwordRecord, createdBy = 'cli', ...fields }) {
    const emailLower = email.trim().toLowerCase();
    const id = `${idPrefix}_${crypto.randomBytes(12).toString('hex')}`;
    const now = new Date();
    await db().runTransaction(async (tx) => {
      if ((await tx.get(indexRef(emailLower))).exists) throw new AppError(409, 'EMAIL_IN_USE');
      tx.create(profileRef(id), {
        [idField]: id, email: email.trim(), emailLower, ...fields, status: 'active',
        lastLoginAt: null, createdBy, schemaVersion: 1, createdAt: now, updatedAt: now,
      });
      tx.create(credRef(id), { ...passwordRecord, passwordChangedAt: now, failedAttempts: 0, lockedUntil: null, lastFailedAt: null });
      tx.create(indexRef(emailLower), { [idField]: id, createdAt: now });
      audit(tx, { type: `${kind}_created`, uid: id, meta: { role: fields.role ?? kind, createdBy } });
    });
    return id;
  }

  // Increment the failure counter; lock the account when it reaches `maxAttempts`. Returns whether it locked.
  async function recordFailure(id, { maxAttempts, lockMs, ip }) {
    return db().runTransaction(async (tx) => {
      const c = (await tx.get(credRef(id))).data();
      const now = new Date();
      const attempts = (c.failedAttempts || 0) + 1;
      const locked = attempts >= maxAttempts;
      tx.update(credRef(id), {
        failedAttempts: locked ? 0 : attempts,
        lockedUntil: locked ? new Date(now.getTime() + lockMs) : c.lockedUntil ?? null,
        lastFailedAt: now,
      });
      audit(tx, { type: locked ? `${kind}_locked` : `${kind}_login_failed`, uid: id, meta: { ip } });
      return locked;
    });
  }

  async function recordSuccess(id, { ip }) {
    await db().runTransaction(async (tx) => {
      tx.update(credRef(id), { failedAttempts: 0, lockedUntil: null });
      tx.update(profileRef(id), { lastLoginAt: new Date(), updatedAt: FieldValue.serverTimestamp() });
      audit(tx, { type: `${kind}_login_succeeded`, uid: id, meta: { ip } });
    });
  }

  async function recordLogout(id) {
    await db().collection('audit_events').add({ type: `${kind}_logout`, uid: id, meta: {}, at: new Date() });
  }

  // A new password also clears any lockout. The caller revokes the account's sessions.
  async function setPassword(id, passwordRecord, byUid) {
    await db().runTransaction(async (tx) => {
      if (!(await tx.get(profileRef(id))).exists) throw new AppError(404, 'NOT_FOUND');
      tx.set(credRef(id), { ...passwordRecord, passwordChangedAt: new Date(), failedAttempts: 0, lockedUntil: null, lastFailedAt: null });
      audit(tx, { type: `${kind}_password_set`, uid: byUid, meta: { [idField]: id } });
    });
  }

  return { findByEmail, get, create, recordFailure, recordSuccess, recordLogout, setPassword, profileRef };
}

module.exports = { createStaffAccounts };
