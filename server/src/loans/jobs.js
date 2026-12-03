// Scheduled housekeeping for loans. Each job is idempotent (it re-checks state inside its own transaction), takes a
// clock for testing, and returns how many records it changed. Registered in src/jobs/index.js.
const { db } = require('../config/firebase');
const config = require('../config');
const { audit } = require('../lib/audit');
const { notifyAdmins, notifyCustomer, notifyAgent } = require('../lib/notify');
const { bump } = require('../lib/versioned');
const { getFileStore } = require('./filestore');
const { timeline, istDate } = require('./common');

const inr = (paise) => new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR' }).format((paise || 0) / 100);
const BATCH = 200;
const MAX_PURGE_ATTEMPTS = 10;

// ACTIVE loans whose next unpaid instalment date has passed (in India) → flag once and tell the customer.
async function markOverdue(now = new Date()) {
  const today = istDate(now);
  const snap = await db().collection('loans')
    .where('status', '==', 'ACTIVE').where('summary.overdue', '==', false).where('summary.nextDueDate', '<', today).limit(BATCH).get();
  let n = 0;
  for (const d of snap.docs) {
    n += await db().runTransaction(async (tx) => {
      const loan = (await tx.get(d.ref)).data();
      if (loan.status !== 'ACTIVE' || loan.summary.overdue || !loan.summary.nextDueDate || loan.summary.nextDueDate >= today) return 0;
      bump(tx, d.ref, loan, { 'summary.overdue': true, 'summary.overdueSince': loan.summary.nextDueDate }, { now });
      timeline(tx, loan.loanId, 'overdue', 'A payment is overdue', now);
      notifyCustomer(tx, loan.uid, { type: 'payment_overdue', requestId: loan.loanId, title: 'Payment overdue', body: 'A payment on your loan is overdue. Please pay as soon as possible.' });
      notifyAdmins(tx, { type: 'payment_overdue', requestId: loan.loanId, title: 'Payment overdue', body: 'A loan has an overdue instalment.' });
      if (loan.assignedAgentId) notifyAgent(tx, loan.assignedAgentId, { type: 'payment_overdue', requestId: loan.loanId, title: 'Payment overdue', body: 'A customer on your list has an overdue instalment.' });
      return 1;
    }, { maxAttempts: 10 });
  }
  return n;
}

// "EMI due soon": one reminder per due date, sent once the next unpaid instalment is due within `dueSoonDays` (India
// dates). The loan remembers which due date it was reminded about (dueReminderFor), so reruns and missed runs are safe.
async function dueSoonScan(now = new Date()) {
  const today = istDate(now);
  const until = istDate(new Date(now.getTime() + config.policy.dueSoonDays * 864e5));
  const snap = await db().collection('loans')
    .where('status', '==', 'ACTIVE').where('summary.nextDueDate', '>=', today).where('summary.nextDueDate', '<=', until).limit(BATCH).get();
  let n = 0;
  for (const d of snap.docs) {
    if (d.data().dueReminderFor === d.data().summary.nextDueDate) continue;
    const sent = await db().runTransaction(async (tx) => {
      const loan = (await tx.get(d.ref)).data();
      const due = loan.summary?.nextDueDate;
      if (loan.status !== 'ACTIVE' || !due || due < today || due > until || loan.dueReminderFor === due) return null;
      tx.update(d.ref, { dueReminderFor: due }); // a marker, not a loan change: no version bump
      notifyCustomer(tx, loan.uid, { type: 'payment_due_soon', requestId: loan.loanId, title: 'Instalment due soon', body: 'Your next loan instalment is due soon. Open the app to pay.' });
      if (loan.assignedAgentId) notifyAgent(tx, loan.assignedAgentId, { type: 'payment_due_soon', requestId: loan.loanId, title: 'Instalment due soon', body: 'A customer on your list has an instalment due soon.' });
      return { uid: loan.uid, loanId: loan.loanId, due };
    }, { maxAttempts: 10 });
    if (!sent) continue;
    n += 1;
    const inst = (await db().collection(`loan_schedules/${sent.loanId}/installments`).where('dueDate', '==', sent.due).limit(1).get()).docs[0]?.data();
    if (inst) await require('../messaging/messaging.service').sendQuiet(sent.uid, 'payment_due_soon', { amount: inr(inst.duePaise - inst.paidPaise), dueDate: sent.due }, { ref: `${sent.loanId}:${sent.due}`, now });
  }
  return n;
}

// Applications waiting longer than the review SLA → one alert to the admin inbox each.
async function reviewSlaScan(now = new Date()) {
  const cutoff = new Date(now.getTime() - config.policy.reviewSlaHours * 3600e3);
  const snap = await db().collection('loans')
    .where('status', '==', 'UNDER_REVIEW').where('slaNotified', '==', false).where('createdAt', '<', cutoff).limit(BATCH).get();
  let n = 0;
  for (const d of snap.docs) {
    n += await db().runTransaction(async (tx) => {
      const loan = (await tx.get(d.ref)).data();
      if (loan.status !== 'UNDER_REVIEW' || loan.slaNotified) return 0;
      tx.update(d.ref, { slaNotified: true });
      notifyAdmins(tx, { type: 'review_sla_breached', requestId: loan.loanId, title: 'Application waiting too long', body: 'A loan application has been waiting for review beyond the target time.' });
      return 1;
    });
  }
  return n;
}

// Files of replaced (superseded) documents, and of purged loans, are deleted from storage. A failed delete is retried on
// the next run; after repeated failures it is parked and an alert is raised instead of retrying forever.
async function purgeFiles() {
  const snap = await db().collection('loan_documents').where('purgePending', '==', true).limit(100).get();
  const store = getFileStore();
  let n = 0;
  for (const d of snap.docs) {
    const doc = d.data();
    try {
      if (doc.fileRef) await store.remove(doc.fileRef);
      await d.ref.update({ purgePending: false, fileRef: null, purgedAt: new Date() });
      n += 1;
    } catch {
      const attempts = (doc.purgeAttempts || 0) + 1;
      if (attempts >= MAX_PURGE_ATTEMPTS) {
        await db().runTransaction(async (tx) => {
          tx.update(d.ref, { purgePending: false, purgeFailed: true, purgeAttempts: attempts });
          notifyAdmins(tx, { type: 'file_purge_failed', requestId: doc.docId, title: 'A stored file could not be deleted', body: 'A document file could not be removed from storage and needs manual cleanup.' });
        });
      } else {
        await d.ref.update({ purgeAttempts: attempts });
      }
    }
  }
  return n;
}

// Retention: some time after a loan ends (closed, rejected, cancelled) the full Aadhaar/PAN/bank numbers are deleted and
// the identity documents are queued for deletion from storage. Masked values and the loan's financial record remain.
async function purgePii(now = new Date()) {
  const snap = await db().collection('loans').where('piiPurged', '==', false).where('piiPurgeAt', '<=', now).limit(BATCH).get();
  let n = 0;
  for (const d of snap.docs) {
    n += await db().runTransaction(async (tx) => {
      const [loanSnap, docs] = await Promise.all([tx.get(d.ref), tx.get(db().collection('loan_documents').where('loanId', '==', d.id))]);
      const loan = loanSnap.data();
      if (loan.piiPurged !== false || !loan.piiPurgeAt || loan.piiPurgeAt.toMillis() > now.getTime()) return 0; // reopened or already done
      tx.delete(db().doc(`loan_pii/${loan.loanId}`));
      docs.docs.filter((x) => x.data().fileRef).forEach((x) => tx.update(x.ref, { purgePending: true }));
      tx.update(d.ref, { kyc: null, bank: null, piiPurged: true, piiPurgedAt: now, updatedAt: now });
      audit(tx, { type: 'pii_purged', uid: 'system', meta: { loanId: loan.loanId } });
      return 1;
    });
  }
  return n;
}

module.exports = { markOverdue, dueSoonScan, reviewSlaScan, purgeFiles, purgePii };
