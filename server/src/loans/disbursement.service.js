// Disbursement is two steps by two different people (four-eyes on money movement):
//   start   — a staff member with `loans.disburse` confirms the loan is ready and begins the payout
//   confirm — a DIFFERENT staff member (who also did not verify the bank details) records the bank UTR; this moves the
//             loan to ACTIVE and creates the repayment schedule in the same transaction.
// The amount paid out must equal the net payout frozen in the signed agreement (principal − charges).
//   utr_index/{UTR}                              = { loanId, at }   a UTR can be used for exactly one loan
//   loan_schedules/{loanId}/installments/{n}     = { n, dueDate, duePaise, paidPaise, status: due|partial|paid }
//   due dates follow loan.emiPlan = { start: this_month|next_month, days[] } (finance/schedule.dueDatesOnDays)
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
const { loanRef, timeline, istDate } = require('./common');
const adminLoans = require('./adminLoans.service');

const confirmSchema = z.object({
  utr: z.string().trim().toUpperCase().pipe(z.string().regex(/^[A-Z0-9]{8,30}$/)),
  amountPaise: z.number().int().positive(),
  remarks: z.string().trim().max(200).optional(),
}).strict();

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

async function confirm(adminId, loanId, raw, idemKey) {
  const b = confirmSchema.parse(raw);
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
    const { patch: docPatch } = documents.enqueue(tx, loan, [{ type: 'disbursement_certificate' }], now);
    bump(tx, loanRef(loanId), loan, {
      ...docPatch,
      status: to,
      disbursement: { ...loan.disbursement, confirmedBy: adminId, disbursedAt: now, amountPaise: b.amountPaise, utr: b.utr, remarks: b.remarks ?? null },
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

module.exports = { start, confirm };
