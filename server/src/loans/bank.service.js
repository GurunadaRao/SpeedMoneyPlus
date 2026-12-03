// Bank details for the payout. The customer submits after approval; staff verify. The account number is stored
// encrypted (loan_pii.bankAccount); the loan carries only the holder name, IFSC and a masked account number.
// Returned bank details are corrected through the common resubmit flow (review.service).
const { db } = require('../config/firebase');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const idempotency = require('../lib/idempotency');
const { notifyAdmins, notifyCustomer } = require('../lib/notify');
const { bump } = require('../lib/versioned');
const { loanRef, timeline } = require('./common');
const { customerLoan } = require('./dto');
const { ownedLoan } = require('./application.service');
const { bankSchema, bankStorage } = require('./schemas');
const adminLoans = require('./adminLoans.service');

// Advisory only: do the words of the customer's name all appear in the account holder's name?
const words = (s) => String(s).toLowerCase().replace(/[^\p{L}\s]/gu, ' ').split(/\s+/).filter(Boolean);
const nameMatches = (holder, user) => {
  const h = words(holder);
  return words(`${user.firstName || ''} ${user.lastName || ''}`).every((w) => h.includes(w));
};

async function submitBank(uid, loanId, raw, idemKey) {
  const b = bankSchema.parse(raw);
  const stored = await idempotency.peek(uid, idemKey, raw);
  if (stored !== undefined) return stored;
  const pre = await ownedLoan(uid, loanId);
  if (pre.status !== 'APPROVED') throw new AppError(409, 'NOT_AT_BANK_STAGE');
  if (pre.returns.bank) throw new AppError(409, 'USE_RESUBMIT'); // a returned bank detail is corrected via /resubmit
  if (pre.checklist.bankSubmitted) throw new AppError(409, 'ALREADY_SUBMITTED');
  const bank = bankStorage(loanId, b);

  return db().runTransaction(async (tx) => {
    const idem = await idempotency.begin(tx, uid, idemKey, raw);
    if (idem.replay !== undefined) return idem.replay;
    const [snap, user] = await Promise.all([tx.get(loanRef(loanId)), tx.get(db().doc(`users/${uid}`))]);
    if (!snap.exists || snap.data().uid !== uid) throw new AppError(404, 'NOT_FOUND');
    const loan = snap.data();
    if (loan.status !== 'APPROVED') throw new AppError(409, 'NOT_AT_BANK_STAGE');
    if (loan.checklist.bankSubmitted) throw new AppError(409, 'ALREADY_SUBMITTED');
    const now = new Date();
    const view = { ...bank.view, nameMatches: nameMatches(b.accountHolderName, user.data() || {}), submittedAt: now };
    tx.update(db().doc(`loan_pii/${loanId}`), { bankAccount: bank.token, updatedAt: now });
    const version = bump(tx, loanRef(loanId), loan, { bank: view, 'checklist.bankSubmitted': true }, { now });
    timeline(tx, loanId, 'bank_submitted', 'Bank details submitted', now);
    audit(tx, { type: 'bank_submitted', uid, meta: { loanId } });
    notifyAdmins(tx, { type: 'bank_submitted', requestId: loanId, title: 'Bank details submitted', body: 'A loan is waiting for bank verification.' });
    const response = customerLoan({ ...loan, bank: view, checklist: { ...loan.checklist, bankSubmitted: true }, version, updatedAt: now });
    idempotency.finish(tx, idem, uid, response, now);
    return response;
  });
}

async function verifyBank(adminId, loanId) {
  await db().runTransaction(async (tx) => {
    const snap = await tx.get(loanRef(loanId));
    if (!snap.exists) throw new AppError(404, 'NOT_FOUND');
    const loan = snap.data();
    if (loan.status !== 'APPROVED') throw new AppError(409, 'NOT_AT_BANK_STAGE');
    if (!loan.checklist.bankSubmitted) throw new AppError(409, 'BANK_NOT_SUBMITTED');
    if (loan.checklist.bankVerified) throw new AppError(409, 'ALREADY_VERIFIED');
    if (Object.keys(loan.returns).length) throw new AppError(409, 'OPEN_RETURNS');
    const now = new Date();
    bump(tx, loanRef(loanId), loan, {
      'checklist.bankVerified': true, 'review.bankVerifiedBy': adminId, 'review.bankVerifiedAt': now,
    }, { now });
    timeline(tx, loanId, 'bank_verified', 'Bank details verified', now);
    audit(tx, { type: 'bank_verified', uid: adminId, meta: { loanId } });
    notifyCustomer(tx, loan.uid, { type: 'bank_verified', requestId: loanId, title: 'Bank details verified', body: 'Next, review and sign your loan agreement.' });
  });
  return adminLoans.get(loanId);
}

module.exports = { submitBank, verifyBank };
