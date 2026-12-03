// Pure rules for the profile edit lock (report §7). No I/O — unit-tested directly.
const config = require('../config');
const { AppError } = require('../errors');

const EDITABLE_FIELDS = ['firstName', 'lastName', 'dob', 'gender', 'address'];
const REASON_CATEGORIES = ['relocation', 'name_correction', 'dob_correction', 'contact_change', 'marriage', 'documentation', 'other'];
const STATUSES = ['pending', 'approved', 'rejected', 'expired', 'cancelled'];

const ms = (t) => (t && t.toMillis ? t.toMillis() : t instanceof Date ? t.getTime() : +t);
const NOTE_MAX = 300;

function validateReason(reason) {
  if (typeof reason !== 'string' || !reason.trim()) throw new AppError(400, 'REASON_REQUIRED');
  const r = reason.trim();
  if (r.length < 10) throw new AppError(400, 'REASON_TOO_SHORT');
  if (r.length > NOTE_MAX || /https?:\/\/|www\.|[<>]/i.test(r)) throw new AppError(400, 'REASON_INVALID');
  return r;
}

// Admin note: required on reject, optional on approve.
function validateNote(note, { required }) {
  const n = typeof note === 'string' ? note.trim() : '';
  if (!n) {
    if (required) throw new AppError(400, 'DECISION_NOTE_REQUIRED');
    return null;
  }
  if (n.length > NOTE_MAX) throw new AppError(400, 'DECISION_NOTE_INVALID');
  return n;
}

// accessGrantedUntil must be in the future and ≤ now + maxGrantHours (report §7.5; "≤" per §7).
function validateGrantUntil(iso, now = new Date()) {
  const d = new Date(iso);
  if (typeof iso !== 'string' || Number.isNaN(d.getTime()) || d <= now) throw new AppError(400, 'INVALID_GRANT_WINDOW');
  if (d.getTime() > now.getTime() + config.policy.maxGrantHours * 3600e3) throw new AppError(400, 'GRANT_WINDOW_TOO_LONG');
  return d;
}

const activeGrantOf = (lock, nowMs = Date.now()) =>
  lock && lock.activeGrant && ms(lock.activeGrant.until) > nowMs ? lock.activeGrant : null;

// Report §7.3 canEdit(). `user`/`lock` are plain doc data (lock may be undefined).
function assertCanEdit({ user, lock, fields, nowMs = Date.now() }) {
  if (fields.some((f) => !EDITABLE_FIELDS.includes(f))) throw new AppError(403, 'FIELD_NOT_GRANTED');
  if (!user.onboardingCompletedAt) return; // still onboarding
  const grant = activeGrantOf(lock, nowMs);
  if (!grant) throw new AppError(403, 'PROFILE_LOCKED');
  if (fields.some((f) => !grant.fields.includes(f))) throw new AppError(403, 'FIELD_NOT_GRANTED');
}

module.exports = { EDITABLE_FIELDS, REASON_CATEGORIES, STATUSES, ms, validateReason, validateNote, validateGrantUntil, activeGrantOf, assertCanEdit };
