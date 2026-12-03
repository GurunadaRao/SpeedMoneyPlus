// What staff can read about a loan. The list and detail views are allow-listed and carry masked identifiers only.
// Full Aadhaar/PAN/account numbers and document links come from two separate endpoints that need `pii.read`,
// and EVERY use is written to the audit trail BEFORE the data is returned (no audit → no data).
const { z } = require('zod');
const { db } = require('../config/firebase');
const config = require('../config');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { dto } = require('../security/dto');
const { getPii } = require('../security/pii');
const referrals = require('./referral.service');
const { nomineePhone } = require('./schemas');
const { getFileStore } = require('./filestore');
const { adminLoan, adminLoanListItem } = require('./dto');
const { maskPhone } = require('../security/mask');
const { loanRef } = require('./common');
const { bump } = require('../lib/versioned');
const { TERMINAL_STATES } = require('./loan.fsm');
const { piiContext } = require('./kyc.service');

const documentView = dto({ docId: true, kind: true, state: true, mime: true, sizeBytes: true, createdAt: true });
const installmentView = dto({ n: true, dueDate: true, duePaise: true, paidPaise: true, status: true, carriedInPaise: true, carriedOutPaise: true });
// The applicant's biodata comes straight from their onboarding profile (users/{uid}); loans don't keep a copy.
const applicantView = dto({
  firstName: true, lastName: true, dob: true, gender: true, email: true, phone: true,
  address: { line1: true, line2: true, city: true, state: true, pincode: true, country: true },
});

const listQuery = z.object({
  status: z.enum(['UNDER_REVIEW', 'APPROVED', 'ACTIVE', 'CLOSED', 'REJECTED', 'CANCELLED']).optional(),
  limit: z.coerce.number().int().min(1).max(50).default(20),
  cursor: z.coerce.number().int().positive().optional(), // createdAt (ms) of the last row of the previous page
}).strict();

async function list(query) {
  const q = listQuery.parse(query);
  let ref = db().collection('loans');
  if (q.status) ref = ref.where('status', '==', q.status);
  ref = ref.orderBy('createdAt', 'desc');
  if (q.cursor) ref = ref.startAfter(new Date(q.cursor));
  const docs = (await ref.limit(q.limit + 1).get()).docs;
  const page = docs.slice(0, q.limit);
  // Who applied and who collects, for the queue cards: one batched read per page (users + agents), masked phone only.
  const uids = [...new Set(page.map((d) => d.data().uid).filter(Boolean))];
  const agentIds = [...new Set(page.map((d) => d.data().assignedAgentId).filter(Boolean))];
  const [users, agents] = await Promise.all([
    uids.length ? db().getAll(...uids.map((u) => db().doc(`users/${u}`))) : [],
    agentIds.length ? db().getAll(...agentIds.map((a) => db().doc(`agents/${a}`))) : [],
  ]);
  const userById = new Map(users.filter((u) => u.exists).map((u) => [u.id, u.data()]));
  const agentById = new Map(agents.filter((a) => a.exists).map((a) => [a.id, a.data()]));
  return {
    loans: page.map((d) => {
      const loan = d.data();
      const u = userById.get(loan.uid);
      const name = [u?.firstName, u?.lastName].filter(Boolean).join(' ');
      return {
        ...adminLoanListItem(loan),
        applicant: { name: name || null, phoneMasked: u?.phone ? maskPhone(u.phone) : null },
        agentName: loan.assignedAgentId ? agentById.get(loan.assignedAgentId)?.name ?? null : null,
      };
    }),
    nextCursor: docs.length > q.limit ? page[page.length - 1].data().createdAt.toMillis() : null,
  };
}

async function load(loanId) {
  const s = await loanRef(loanId).get();
  if (!s.exists) throw new AppError(404, 'NOT_FOUND');
  return s.data();
}

// Roles without `pii.read` (support) see the applicant's name, city and a masked phone/email — not the full contact
// details, date of birth or street address (the docs promise "masked data only" for that role).
const maskEmail = (e) => (typeof e === 'string' ? e.replace(/^(.).*(@.*)$/, '$1***$2') : e);
function limitedApplicant(a) {
  if (!a) return a;
  const { firstName, lastName, gender, phone, email, address } = a;
  return {
    firstName, lastName, gender, phone: phone ? maskPhone(phone) : phone, email: maskEmail(email),
    address: address ? { city: address.city, state: address.state, pincode: address.pincode } : address,
  };
}

async function get(loanId, { fullApplicant = true } = {}) {
  const loan = await load(loanId);
  const [user, docs, agreement, schedule] = await Promise.all([
    db().doc(`users/${loan.uid}`).get(),
    db().collection('loan_documents').where('loanId', '==', loanId).orderBy('createdAt', 'asc').get(),
    db().doc(`loan_agreements/${loanId}`).get(),
    loan.summary ? db().collection(`loan_schedules/${loanId}/installments`).orderBy('n', 'asc').get() : null,
  ]);
  const ag = agreement.exists ? agreement.data() : null;
  return {
    loan: adminLoan(loan),
    applicant: user.exists ? (fullApplicant ? applicantView(user.data()) : limitedApplicant(applicantView(user.data()))) : null,
    documents: docs.docs.map((d) => documentView(d.data())),
    schedule: schedule ? schedule.docs.map((d) => installmentView(d.data())) : [],
    agreement: ag ? { kfsHash: ag.kfsHash, signedAt: ag.signedAt ? ag.signedAt.toDate().toISOString() : null } : null,
  };
}

async function writeAudit(event) {
  const batch = db().batch();
  audit(batch, event);
  await batch.commit();
}

async function viewPii(adminId, loanId) {
  const loan = await load(loanId);
  if (loan.piiPurged) throw new AppError(410, 'PII_PURGED');
  const snap = await db().doc(`loan_pii/${loanId}`).get();
  if (!snap.exists) throw new AppError(404, 'NO_KYC_DATA');
  const p = snap.data();
  const referral = loan.referral ? (await referrals.col().doc(loan.referral.referralId).get()).data() : null;
  const fields = [...['aadhaar', 'pan', 'bankAccount'].filter((f) => p[f]), ...(loan.nominee?.phoneToken ? ['nomineePhone'] : []), ...(referral?.phoneToken ? ['referralPhone'] : [])];
  await writeAudit({ type: 'pii_viewed', uid: adminId, meta: { loanId, fields } }); // first: no audit record, no data
  const pii = getPii();
  return {
    ...(loan.nominee?.phoneToken ? { nomineePhone: nomineePhone(loanId, loan.nominee) } : {}),
    ...(referral?.phoneToken ? { referralPhone: referrals.referralPhone(referral) } : {}),
    ...(p.aadhaar ? { aadhaarNumber: pii.decrypt(p.aadhaar, piiContext(loanId, 'aadhaar')) } : {}),
    ...(p.pan ? { panNumber: pii.decrypt(p.pan, piiContext(loanId, 'pan')) } : {}),
    ...(p.bankAccount ? { bankAccountNumber: pii.decrypt(p.bankAccount, piiContext(loanId, 'bankAccount')) } : {}),
  };
}

async function documentUrl(adminId, loanId, docId) {
  const s = await db().doc(`loan_documents/${docId}`).get();
  if (!s.exists || s.data().loanId !== loanId) throw new AppError(404, 'NOT_FOUND');
  const d = s.data();
  if (!d.fileRef) throw new AppError(410, 'DOCUMENT_PURGED');
  await writeAudit({ type: 'document_viewed', uid: adminId, meta: { loanId, docId, kind: d.kind } });
  const ttl = config.policy.documentUrlTtlSec;
  return { url: await getFileStore().signedReadUrl(d.fileRef, ttl), expiresInSec: ttl };
}

// Soft delete (Phase 3 M1.2): only a loan that has ended. The record, its ledger and its files are kept permanently
// (decision D-D); the loan disappears from the customer's app and is marked deleted for staff.
const deleteSchema = z.object({ reason: z.string().trim().min(5).max(500), confirm: z.literal('DELETE') }).strict();

async function remove(adminId, loanId, raw) {
  const b = deleteSchema.parse(raw);
  return db().runTransaction(async (tx) => {
    const snap = await tx.get(loanRef(loanId));
    if (!snap.exists) throw new AppError(404, 'NOT_FOUND');
    const loan = snap.data();
    if (loan.deletedAt) return adminLoan(loan); // idempotent
    if (!TERMINAL_STATES.includes(loan.status)) throw new AppError(409, 'LOAN_NOT_TERMINAL');
    const now = new Date();
    const patch = { deletedAt: now, deletedBy: adminId, deleteReason: b.reason };
    bump(tx, loanRef(loanId), loan, patch, { now });
    audit(tx, { type: 'loan_deleted', uid: adminId, meta: { loanId, reason: b.reason } });
    return adminLoan({ ...loan, ...patch, version: loan.version + 1, updatedAt: now });
  });
}

module.exports = { list, get, viewPii, documentUrl, load, documentView, installmentView, remove };
