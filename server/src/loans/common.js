// Small shared helpers for the loan modules.
const crypto = require('node:crypto');
const { db } = require('../config/firebase');
const { AppError } = require('../errors');

const newId = (prefix) => `${prefix}_${crypto.randomBytes(12).toString('hex')}`;
const ID = (prefix) => new RegExp(`^${prefix}_[a-f0-9]{24}$`);

// Path parameters are validated before they ever reach a Firestore path. A malformed id is a plain 404.
function param(req, name, prefix) {
  const v = req.params[name];
  if (typeof v !== 'string' || !ID(prefix).test(v)) throw new AppError(404, 'NOT_FOUND');
  return v;
}

// Calendar date in India (UTC+5:30) as YYYY-MM-DD: due dates and "overdue" are judged on the borrower's day.
const istDate = (d = new Date()) => new Date(d.getTime() + 19800e3).toISOString().slice(0, 10);

const loanRef = (loanId) => db().doc(`loans/${loanId}`);

// Customer-safe history line (no internal notes, no PII).
function timeline(tx, loanId, type, title, now = new Date()) {
  tx.create(db().collection(`loan_timeline/${loanId}/events`).doc(), { type, title, at: now });
}

const sha256 = (v) => crypto.createHash('sha256').update(v).digest('hex');

// AAD context for an encrypted loan field: a ciphertext copied to another loan or field will not decrypt.
const piiContext = (loanId, field) => `loan_pii/${loanId}#${field}`;

module.exports = { piiContext, newId, ID, param, istDate, loanRef, timeline, sha256 };
