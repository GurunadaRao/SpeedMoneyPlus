// Small shared helpers for the loan modules.
const crypto = require('node:crypto');
const { db } = require('../config/firebase');
const { AppError } = require('../errors');

const newId = (prefix) => `${prefix}_${crypto.randomBytes(12).toString('hex')}`;

// IDs people read, type and print: a letter prefix + Crockford base32 (no I, L, O, U), random so they cannot be
// counted or guessed. Loan number and customer ID: 12 characters (45 random bits); receipt number: 15 (65 bits).
// ponytail: a clash is left to tx.create / createUser to refuse (odds ~1 in 10^4 after 100k loans); add a retry if volume grows.
const B32 = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
const code = (n) => Array.from(crypto.randomBytes(n), (b) => B32[b & 31]).join('');
const newLoanId = () => `SML${code(9)}`; // SMLK7Q2M9X4P
const newCustomerId = () => `SMC${code(9)}`; // SMC3HV8QW1ZR
const newReceiptNo = () => `RC${code(13)}`; // RC7Q2M9X4PK3HV8
// A loan id inside a larger pattern. ln_…: loans opened before short loan numbers.
const LOAN_ID = '(?:SML[0-9A-HJKMNP-TV-Z]{9}|ln_[a-f0-9]{24})';
const ID = (prefix) => new RegExp(prefix === 'ln' ? `^${LOAN_ID}$` : `^${prefix}_[a-f0-9]{24}$`);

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

module.exports = { piiContext, newId, newLoanId, newCustomerId, newReceiptNo, LOAN_ID, ID, param, istDate, loanRef, timeline, sha256 };
