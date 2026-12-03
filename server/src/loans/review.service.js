// Underwriting: staff send items back, approve or reject; the customer corrects what was returned.
// Return/resubmit is one-directional on purpose: only staff can return, only the customer can resubmit, and a resubmit
// must quote the loan's current `version` (so it can never overwrite a change made meanwhile).
//   loans.returns = { <field>: { reason, note, at, by } }   fields: aadhaarNumber panNumber aadhaar pan selfie signature asset bank nominee
const risk = require('../risk/risk.service');
const { z } = require('zod');
const { db, FieldValue } = require('../config/firebase');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const idempotency = require('../lib/idempotency');
const { notifyAdmins, notifyCustomer } = require('../lib/notify');
const { bump } = require('../lib/versioned');
const { aadhaar, pan } = require('../lib/validators');
const { getPii } = require('../security/pii');
const { maskAadhaar, maskPan } = require('../security/mask');
const lending = require('./lending');
const referrals = require('./referral.service');
const { fsm, terminalFields } = require('./loan.fsm');
const { loanRef, timeline } = require('./common');
const { customerLoan } = require('./dto');
const { ownedLoan } = require('./application.service');
const { inspect, docRecord, piiContext } = require('./kyc.service');
const { nomineeSchema, bankSchema, fileRefSchema, bankStorage, nomineeStorage } = require('./schemas');
const adminLoans = require('./adminLoans.service');

const DOC_KINDS = ['aadhaar', 'pan', 'selfie', 'signature', 'asset'];
const IDENTIFIER_FIELDS = ['aadhaarNumber', 'panNumber'];
const RETURNABLE = [...IDENTIFIER_FIELDS, ...DOC_KINDS, 'bank', 'nominee'];
const CHANGEABLE = ['UNDER_REVIEW', 'APPROVED'];

const docsQuery = (loanId) => db().collection('loan_documents').where('loanId', '==', loanId);

const returnSchema = z.object({
  fields: z.array(z.enum(RETURNABLE)).min(1).max(RETURNABLE.length),
  reason: z.string().trim().min(5).max(300),
  note: z.string().trim().max(300).optional(),
  expectedVersion: z.number().int().min(1).optional(),
}).strict();
const clearSchema = z.object({ fields: z.array(z.enum(RETURNABLE)).min(1).max(RETURNABLE.length) }).strict();
const rejectSchema = z.object({ remarks: z.string().trim().min(5).max(500) }).strict();
const resubmitSchema = z.object({
  expectedVersion: z.number().int().min(1),
  aadhaarNumber: aadhaar.optional(),
  panNumber: pan.optional(),
  documents: z.object(Object.fromEntries(DOC_KINDS.map((k) => [k, fileRefSchema.optional()]))).strict().optional(),
  bank: bankSchema.optional(),
  nominee: nomineeSchema.optional(),
}).strict();

function assertReturnable(loan, field) {
  const c = loan.checklist;
  const ok = DOC_KINDS.includes(field) || IDENTIFIER_FIELDS.includes(field)
    ? c.documentsSubmitted && !c.kycVerified && (field !== 'asset' || loan.assetDocRequired)
    : field === 'bank' ? c.bankSubmitted && !c.bankVerified
      : !c.agreementSigned; // nominee
  if (!ok) throw new AppError(409, 'FIELD_NOT_RETURNABLE', undefined, { field });
}

const must = (snap) => { if (!snap.exists) throw new AppError(404, 'NOT_FOUND'); return snap.data(); };
const changeable = (loan) => { if (!CHANGEABLE.includes(loan.status)) throw new AppError(409, 'LOAN_CLOSED_FOR_CHANGES'); };

async function returnFields(adminId, loanId, raw) {
  const b = returnSchema.parse(raw);
  const asked = [...new Set(b.fields)];
  await db().runTransaction(async (tx) => {
    const [snap, docs] = await Promise.all([tx.get(loanRef(loanId)), tx.get(docsQuery(loanId))]);
    const loan = must(snap);
    changeable(loan);
    asked.forEach((f) => assertReturnable(loan, f));
    const fresh = asked.filter((f) => !loan.returns[f]);
    if (!fresh.length) throw new AppError(409, 'ALREADY_RETURNED');
    const now = new Date();

    for (const f of fresh.filter((x) => DOC_KINDS.includes(x))) {
      const current = docs.docs.find((d) => d.data().kind === f && ['submitted', 'accepted'].includes(d.data().state));
      if (current) tx.update(current.ref, { state: 'returned', returnedAt: now });
    }
    const patch = Object.fromEntries(fresh.map((f) => [`returns.${f}`, { reason: b.reason, note: b.note ?? null, at: now, by: adminId }]));
    if (fresh.includes('bank')) patch['checklist.bankSubmitted'] = false;
    bump(tx, loanRef(loanId), loan, patch, { expectedVersion: b.expectedVersion, now });
    timeline(tx, loanId, 'returned', 'Some details need to be corrected', now);
    audit(tx, { type: 'loan_fields_returned', uid: adminId, meta: { loanId, fields: fresh } });
    notifyCustomer(tx, loan.uid, { type: 'loan_returned', requestId: loanId, title: 'Action needed on your application', body: 'Some details need to be corrected. Open your application to see which.' });
  });
  return adminLoans.get(loanId);
}

async function clearReturns(adminId, loanId, raw) {
  const b = clearSchema.parse(raw);
  const asked = [...new Set(b.fields)];
  await db().runTransaction(async (tx) => {
    const [snap, docs] = await Promise.all([tx.get(loanRef(loanId)), tx.get(docsQuery(loanId))]);
    const loan = must(snap);
    changeable(loan);
    if (asked.some((f) => !loan.returns[f])) throw new AppError(409, 'FIELD_NOT_RETURNED');
    const now = new Date();
    for (const f of asked.filter((x) => DOC_KINDS.includes(x))) {
      const returned = docs.docs.find((d) => d.data().kind === f && d.data().state === 'returned');
      if (returned) tx.update(returned.ref, { state: 'submitted' });
    }
    const patch = Object.fromEntries(asked.map((f) => [`returns.${f}`, FieldValue.delete()]));
    if (asked.includes('bank')) patch['checklist.bankSubmitted'] = true;
    bump(tx, loanRef(loanId), loan, patch, { now });
    timeline(tx, loanId, 'return_cleared', 'A requested correction was withdrawn', now);
    audit(tx, { type: 'loan_returns_cleared', uid: adminId, meta: { loanId, fields: asked } });
  });
  return adminLoans.get(loanId);
}

async function approve(adminId, loanId) {
  await risk.gate(loanId); // a blocking watchlist match stops approval
  await db().runTransaction(async (tx) => {
    const [snap, docs] = await Promise.all([tx.get(loanRef(loanId)), tx.get(docsQuery(loanId))]);
    const loan = must(snap);
    const to = fsm.assert(loan.status, 'approve');
    if (!loan.checklist.documentsSubmitted) throw new AppError(409, 'DOCUMENTS_MISSING');
    if (Object.keys(loan.returns).length) throw new AppError(409, 'OPEN_RETURNS');
    const user = await tx.get(db().doc(`users/${loan.uid}`));
    const now = new Date();

    docs.docs.filter((d) => d.data().state === 'submitted').forEach((d) => tx.update(d.ref, { state: 'accepted' }));
    if (user.exists && user.data().accountStatus === 'pending_kyc') tx.update(user.ref, { accountStatus: 'active', kycVerifiedAt: now, updatedAt: now });
    bump(tx, loanRef(loanId), loan, {
      status: to, 'checklist.kycVerified': true,
      review: { ...(loan.review || {}), kycVerifiedBy: adminId, kycVerifiedAt: now, decidedBy: adminId, decidedAt: now },
    }, { now });
    timeline(tx, loanId, 'approved', 'Application approved', now);
    audit(tx, { type: 'loan_approved', uid: adminId, meta: { loanId } });
    notifyCustomer(tx, loan.uid, { type: 'loan_approved', requestId: loanId, title: 'Application approved', body: 'Your application was approved. Please add your bank details to continue.' });
  });
  return adminLoans.get(loanId);
}

async function reject(adminId, loanId, raw) {
  const b = rejectSchema.parse(raw);
  await db().runTransaction(async (tx) => {
    const snap = await tx.get(loanRef(loanId));
    const loan = must(snap);
    const to = fsm.assert(loan.status, 'reject');
    if (loan.disbursement?.startedBy) throw new AppError(409, 'DISBURSEMENT_IN_PROGRESS');
    const lp = await lending.read(tx, loan.uid);
    const now = new Date();
    bump(tx, loanRef(loanId), loan, {
      status: to, rejectionReason: b.remarks, rejectedAt: now,
      review: { ...(loan.review || {}), decidedBy: adminId, decidedAt: now }, ...terminalFields(now),
    }, { now });
    lending.release(tx, lp, { rejected: true, now });
    timeline(tx, loanId, 'rejected', 'Application rejected', now);
    audit(tx, { type: 'loan_rejected', uid: adminId, meta: { loanId } }); // the free-text remarks stay on the loan, not in the audit trail
    notifyCustomer(tx, loan.uid, { type: 'loan_rejected', requestId: loanId, title: 'Application update', body: 'Your application could not be approved. Open it to see the reason.' });
  });
  return adminLoans.get(loanId);
}

// A customer who reached the rejection cap can be re-enabled by a senior staff member.
async function resetLending(adminId, uid) {
  await db().runTransaction(async (tx) => {
    const lp = await lending.read(tx, uid);
    lending.reset(tx, lp, new Date());
    audit(tx, { type: 'lending_reset', uid: adminId, meta: { customerUid: uid } });
  });
  return { ok: true };
}

async function resubmit(uid, loanId, raw, idemKey) {
  const b = resubmitSchema.parse(raw);
  const stored = await idempotency.peek(uid, idemKey, raw);
  if (stored !== undefined) return stored;
  const pre = await ownedLoan(uid, loanId);
  changeable(pre);
  if (b.expectedVersion !== pre.version) throw new AppError(409, 'VERSION_CONFLICT');
  const sent = [...IDENTIFIER_FIELDS.filter((k) => b[k]), ...Object.keys(b.documents || {}).filter((k) => b.documents[k]), ...(b.bank ? ['bank'] : []), ...(b.nominee ? ['nominee'] : [])];
  if (!sent.length) throw new AppError(400, 'VALIDATION_ERROR');
  const notReturned = sent.filter((k) => !pre.returns[k]);
  if (notReturned.length) throw new AppError(409, 'FIELD_NOT_RETURNED', undefined, { fields: notReturned }); // only returned items may change

  const checked = await Promise.all(Object.entries(b.documents || {}).filter(([, d]) => d).map(([kind, d]) => inspect(loanId, kind, d.fileRef)));
  const pii = getPii();
  const tokens = {
    ...(b.aadhaarNumber ? { aadhaar: pii.encrypt(b.aadhaarNumber, piiContext(loanId, 'aadhaar')) } : {}),
    ...(b.panNumber ? { pan: pii.encrypt(b.panNumber, piiContext(loanId, 'pan')) } : {}),
  };
  const bank = b.bank ? bankStorage(loanId, b.bank) : null;
  if (bank) tokens.bankAccount = bank.token;
  // A referral is fixed once attached, so its (encrypted) number can be read before the transaction.
  const referrerPhone = b.nominee && pre.referral ? referrals.referralPhone((await referrals.col().doc(pre.referral.referralId).get()).data()) : null;

  return db().runTransaction(async (tx) => {
    const idem = await idempotency.begin(tx, uid, idemKey, raw);
    if (idem.replay !== undefined) return idem.replay;
    const [snap, docs, user] = await Promise.all([tx.get(loanRef(loanId)), tx.get(docsQuery(loanId)), tx.get(db().doc(`users/${uid}`))]);
    if (!snap.exists || snap.data().uid !== uid) throw new AppError(404, 'NOT_FOUND');
    const loan = snap.data();
    changeable(loan);
    if (loan.version !== b.expectedVersion) throw new AppError(409, 'VERSION_CONFLICT');
    if (sent.some((k) => !loan.returns[k])) throw new AppError(409, 'FIELD_NOT_RETURNED');
    const now = new Date();

    // new documents must differ from the ones being replaced and from every other document on the loan
    const current = docs.docs.filter((d) => ['submitted', 'accepted'].includes(d.data().state));
    for (const c of checked) {
      const old = docs.docs.find((d) => d.data().kind === c.kind && d.data().state === 'returned');
      if (!old) throw new AppError(409, 'FIELD_NOT_RETURNED');
      if (old.data().sha256 === c.sha256) throw new AppError(422, 'SAME_DOCUMENT'); // the very file that was returned
      if (current.some((d) => d.data().sha256 === c.sha256) || checked.filter((x) => x.sha256 === c.sha256).length > 1) throw new AppError(422, 'DUPLICATE_DOCUMENT');
    }
    if (b.nominee && (b.nominee.phone === user.data()?.phone || b.nominee.phone === referrerPhone)) throw new AppError(422, 'INVALID_NOMINEE_PHONE');

    for (const c of checked) {
      const old = docs.docs.find((d) => d.data().kind === c.kind && d.data().state === 'returned');
      tx.update(old.ref, { state: 'superseded', purgePending: true, supersededAt: now }); // the returned file is deleted by the cleanup job
      const [id, rec] = docRecord(loan, c, now);
      tx.create(db().collection('loan_documents').doc(id), rec);
    }
    if (Object.keys(tokens).length) tx.update(db().doc(`loan_pii/${loanId}`), { ...tokens, updatedAt: now });

    const next = { ...loan, returns: { ...loan.returns }, checklist: { ...loan.checklist }, kyc: loan.kyc ? { ...loan.kyc } : null };
    sent.forEach((k) => delete next.returns[k]);
    if (b.aadhaarNumber) next.kyc.aadhaarMasked = maskAadhaar(b.aadhaarNumber);
    if (b.panNumber) next.kyc.panMasked = maskPan(b.panNumber);
    if (bank) { next.bank = { ...bank.view, submittedAt: now }; next.checklist.bankSubmitted = true; }
    if (b.nominee) next.nominee = nomineeStorage(loanId, b.nominee);
    next.version = loan.version + 1;
    next.updatedAt = now;
    tx.set(loanRef(loanId), next);

    timeline(tx, loanId, 'resubmitted', 'Corrections submitted', now);
    audit(tx, { type: 'loan_fields_resubmitted', uid, meta: { loanId, fields: sent } });
    notifyAdmins(tx, { type: 'loan_resubmitted', requestId: loanId, title: 'Corrections submitted', body: 'A returned application has been corrected.' });
    const response = customerLoan(next);
    idempotency.finish(tx, idem, uid, response, now);
    return response;
  });
}

module.exports = { returnFields, clearReturns, approve, reject, resetLending, resubmit, RETURNABLE };
