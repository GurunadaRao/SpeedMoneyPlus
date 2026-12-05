// Disbursement is two steps by two different people (four-eyes on money movement):
//   start   — a staff member with `loans.disburse` confirms the loan is ready and begins the payout
//   confirm — a DIFFERENT staff member (who also did not verify the bank details) records the bank UTR; this moves the
//             loan to ACTIVE and creates the repayment schedule in the same transaction.
// The amount paid out must equal the net payout frozen in the signed agreement (principal − charges).
//   utr_index/{UTR}                              = { loanId, at }   a UTR can be used for exactly one loan
//   loan_schedules/{loanId}/installments/{n}     = { n, dueDate, duePaise, paidPaise, status: due|partial|paid }
//   due dates follow loan.emiPlan = { start: this_month|next_month, days[] } (finance/schedule.dueDatesOnDays)
const crypto = require('node:crypto');
const { z } = require('zod');
const config = require('../config');
const { db } = require('../config/firebase');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const idempotency = require('../lib/idempotency');
const { notifyCustomer, notifyAdmins } = require('../lib/notify');
const documents = require('../documents/document.service');
const { bump } = require('../lib/versioned');
const { buildSchedule } = require('../finance');
const { fsm } = require('./loan.fsm');
const { loanRef, timeline, istDate, sha256 } = require('./common');
const adminLoans = require('./adminLoans.service');
const { getFileStore } = require('./filestore');
const { sniff } = require('./kyc.service');

const confirmSchema = z.object({
  utr: z.string().trim().toUpperCase().pipe(z.string().regex(/^[A-Z0-9]{8,30}$/)),
  amountPaise: z.number().int().positive(),
  remarks: z.string().trim().max(200).optional(),
  proofFileRef: z.string().max(220).optional(),
}).strict();

// Payout proof: a screenshot / bank advice of the transfer to the customer, which the customer can see on their loan.
//   loan.disbursement.proof = { fileRef, mime, sizeBytes, sha256, uploadedBy, uploadedAt }   (one per loan, never replaced)
// Files: speedmoney/payout/<loanId>_<utc>_<random> in the private file store (ids only, like notary papers).
const PROOF_MIMES = ['image/jpeg', 'image/png', 'application/pdf'];
const proofSignSchema = z.object({ mime: z.enum(PROOF_MIMES), sizeBytes: z.number().int().min(1) }).strict();
const proofSchema = z.object({ fileRef: z.string().max(220) }).strict();
// payout/<loanId>_disbursement_<UTC time>_<128 random bits>: id + type first, like every other stored file.
const proofRefPattern = (loanId) => new RegExp(`^payout/${loanId}_disbursement_\\d{8}T\\d{6}Z_[a-f0-9]{32}$`);
const stamp = (d) => d.toISOString().replace(/[-:]/g, '').replace(/\.\d{3}Z$/, 'Z');
// Proof may be added once the payout has started (with the confirm) or later on a paid-out loan that has none yet.
const proofOpen = (loan) => Boolean(loan.disbursement?.startedBy) && !loan.disbursement?.proof && !['REJECTED', 'CANCELLED'].includes(loan.status);

const installmentRef = (loanId, n) => db().doc(`loan_schedules/${loanId}/installments/${n}`);

function assertReady(loan) {
  const c = loan.checklist;
  if (loan.status !== 'APPROVED' || !c.kycVerified || !c.bankVerified || !c.agreementSigned || Object.keys(loan.returns).length) {
    throw new AppError(409, 'DISBURSEMENT_NOT_READY');
  }
}

async function start(adminId, loanId) {
  await db().runTransaction(async (tx) => {
    const snap = await tx.get(loanRef(loanId));
    if (!snap.exists) throw new AppError(404, 'NOT_FOUND');
    const loan = snap.data();
    assertReady(loan);
    if (loan.disbursement?.startedBy) throw new AppError(409, 'ALREADY_STARTED');
    const now = new Date();
    bump(tx, loanRef(loanId), loan, { 'disbursement.startedBy': adminId, 'disbursement.startedAt': now }, { now });
    audit(tx, { type: 'disbursement_started', uid: adminId, meta: { loanId } });
    notifyCustomer(tx, loan.uid, { type: 'disbursement_started', requestId: loanId, title: 'Payout started', body: 'We have started sending your loan amount to your bank account.' });
  });
  return adminLoans.get(loanId);
}

async function signProof(adminId, loanId, raw) {
  const b = proofSignSchema.parse(raw);
  const loan = (await loanRef(loanId).get()).data();
  if (!loan) throw new AppError(404, 'NOT_FOUND');
  if (!proofOpen(loan)) throw new AppError(409, loan.disbursement?.proof ? 'PROOF_ALREADY_ADDED' : 'NOT_STARTED');
  if (b.sizeBytes > config.policy.maxUploadBytes) throw new AppError(422, 'FILE_TOO_LARGE');
  const fileRef = `payout/${loanId}_disbursement_${stamp(new Date())}_${crypto.randomBytes(16).toString('hex')}`;
  const upload = await getFileStore().signUpload({ fileRef, mime: b.mime, maxBytes: config.policy.maxUploadBytes });
  return { fileRef, upload, expiresInSec: config.policy.uploadUrlTtlSec };
}

// Outside any transaction: the server reads what was uploaded and decides the file type itself.
async function readProof(adminId, loanId, fileRef) {
  if (!proofRefPattern(loanId).test(fileRef)) throw new AppError(422, 'INVALID_FILE_REF');
  const buf = await getFileStore().read(fileRef, config.policy.maxUploadBytes);
  if (!buf || !buf.length) throw new AppError(422, 'FILE_NOT_UPLOADED');
  const mime = sniff(buf);
  if (!PROOF_MIMES.includes(mime)) throw new AppError(422, 'UNSUPPORTED_FILE_TYPE');
  return { fileRef, mime, sizeBytes: buf.length, sha256: sha256(buf), uploadedBy: adminId, uploadedAt: new Date() };
}

// Proof for a loan that was paid out without one.
async function attachProof(adminId, loanId, raw) {
  const b = proofSchema.parse(raw);
  const proof = await readProof(adminId, loanId, b.fileRef);
  await db().runTransaction(async (tx) => {
    const snap = await tx.get(loanRef(loanId));
    if (!snap.exists) throw new AppError(404, 'NOT_FOUND');
    const loan = snap.data();
    if (loan.disbursement?.proof) throw new AppError(409, 'PROOF_ALREADY_ADDED');
    if (!loan.disbursement?.disbursedAt) throw new AppError(409, 'NOT_DISBURSED'); // before payout: attach it with the confirm
    const now = new Date();
    bump(tx, loanRef(loanId), loan, { 'disbursement.proof': proof }, { now });
    audit(tx, { type: 'payout_proof_added', uid: adminId, meta: { loanId, mime: proof.mime, sizeBytes: proof.sizeBytes } });
    notifyCustomer(tx, loan.uid, { type: 'payout_proof_added', requestId: loanId, title: 'Payout proof added', body: 'Proof of your loan payout is now on your loan page.' });
  });
  return adminLoans.get(loanId);
}

// A short-lived link to the proof. Customers: their own paid-out loan only. Staff: any, audited.
async function proofLink(loanId, { uid, adminId }) {
  const loan = (await loanRef(loanId).get()).data();
  if (!loan || (uid && (loan.uid !== uid || loan.deletedAt || !loan.disbursement?.disbursedAt))) throw new AppError(404, 'NOT_FOUND');
  const proof = loan.disbursement?.proof;
  if (!proof) throw new AppError(404, 'NO_PROOF');
  if (adminId) await db().collection('audit_events').add({ type: 'payout_proof_viewed', uid: adminId, meta: { loanId }, at: new Date() });
  const ttl = config.policy.documentUrlTtlSec;
  return { url: await getFileStore().signedReadUrl(proof.fileRef, ttl), mime: proof.mime, expiresInSec: ttl };
}

async function confirm(adminId, loanId, raw, idemKey) {
  const b = confirmSchema.parse(raw);
  const proof = b.proofFileRef ? await readProof(adminId, loanId, b.proofFileRef) : null;
  await db().runTransaction(async (tx) => {
    const idem = await idempotency.begin(tx, adminId, idemKey, raw);
    if (idem.replay !== undefined) return;
    const [snap, utrSnap] = await Promise.all([tx.get(loanRef(loanId)), tx.get(db().doc(`utr_index/${b.utr}`))]);
    if (!snap.exists) throw new AppError(404, 'NOT_FOUND');
    const loan = snap.data();
    const to = fsm.assert(loan.status, 'disburse');
    assertReady(loan);
    if (!loan.disbursement?.startedBy) throw new AppError(409, 'NOT_STARTED');
    if (config.payoutSeparation && (adminId === loan.disbursement.startedBy || adminId === loan.review?.bankVerifiedBy)) throw new AppError(403, 'SEPARATION_OF_DUTIES');
    if (b.amountPaise !== loan.quote.netDisbursalPaise) throw new AppError(422, 'AMOUNT_MISMATCH');
    if (utrSnap.exists) throw new AppError(409, 'UTR_ALREADY_USED');
    const now = new Date();

    // On the EMI day(s) the customer signed for, from this month or the next (their choice); loans signed before EMI
    // days existed keep the old rule (one period after payout).
    const schedule = buildSchedule(istDate(now), loan.terms.frequency, loan.quote.instalments, loan.emiPlan ?? null);
    for (const i of schedule) tx.create(installmentRef(loanId, i.n), { ...i, status: 'due' });
    tx.create(db().doc(`utr_index/${b.utr}`), { loanId, at: now });
    const { patch: docPatch } = documents.enqueue(tx, loan, [{ type: 'disbursement_invoice' }], now);
    bump(tx, loanRef(loanId), loan, {
      ...docPatch,
      status: to,
      disbursement: { ...loan.disbursement, confirmedBy: adminId, disbursedAt: now, amountPaise: b.amountPaise, utr: b.utr, remarks: b.remarks ?? null, ...(proof ? { proof } : {}) },
      summary: { outstandingPaise: loan.quote.totalPayablePaise, paidPaise: 0, nextDueDate: schedule[0].dueDate, overdue: false, instalmentCount: schedule.length },
    }, { now });
    timeline(tx, loanId, 'disbursed', 'Loan amount sent to your bank account', now);
    audit(tx, { type: 'disbursement_confirmed', uid: adminId, meta: { loanId, amountPaise: b.amountPaise } });
    notifyCustomer(tx, loan.uid, { type: 'loan_disbursed', requestId: loanId, title: 'Loan disbursed', body: 'Your loan amount has been sent to your bank account.' });
    notifyAdmins(tx, { type: 'loan_disbursed', requestId: loanId, title: 'Loan disbursed', body: 'A loan payout was confirmed. The loan is now active.' });
    idempotency.finish(tx, idem, adminId, { ok: true }, now);
  });
  return adminLoans.get(loanId);
}

module.exports = { start, confirm, signProof, attachProof, proofLink };
