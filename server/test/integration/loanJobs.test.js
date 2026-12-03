// Phase 10: overdue marking, review-SLA alerts, file clean-up with retry, retention purge, scheduler endpoint. Run via: npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq } = require('../helpers/emu');
const L = require('../helpers/loans');
const jobs = require('../../src/jobs');
const { getFileStore } = require('../../src/loans/filestore');
const { istDate } = require('../../src/loans/common');

test('loan jobs', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, db, config } = h;
  const A = await admin('admin', `job-a-${uniq('x')}@loan-test.in`);
  const B = await admin('admin', `job-b-${uniq('x')}@loan-test.in`);
  const C = await admin('admin', `job-c-${uniq('x')}@loan-test.in`);
  const uw = await admin('underwriter');
  const product = await L.newProduct(h, A);
  const staff = { starter: A, confirmer: B, verifier: C };
  const active = async () => { const c = await customer(uniq('jc')); return { c, loanId: await L.activeLoan(h, staff, c, product.productId) }; };
  const loanDoc = async (loanId) => (await db().doc(`loans/${loanId}`).get()).data();
  const day = (n) => new Date(Date.now() + n * 864e5);
  const notes = async (uid, type) => (await db().collection(`users/${uid}/notifications`).where('type', '==', type).get()).docs.map((d) => d.data());
  const manualRef = () => uniq('REF').toUpperCase().padEnd(12, 'X');

  await t.test('jobs are registered for the scheduler', () => {
    for (const n of ['markOverdue', 'reviewSlaScan', 'purgeFiles', 'purgePii']) assert.ok(jobs.names.includes(n), n);
  });

  await t.test('markOverdue: flags a loan once when an instalment date has passed, and not before', async () => {
    const late = await active(); const fine = await active();
    await db().doc(`loans/${late.loanId}`).update({ 'summary.nextDueDate': istDate(day(-2)) });
    await db().doc(`loans/${fine.loanId}`).update({ 'summary.nextDueDate': istDate(new Date()) }); // due today is not overdue yet
    assert.ok((await jobs.markOverdue()) >= 1);
    const l = await loanDoc(late.loanId);
    assert.equal(l.summary.overdue, true);
    assert.equal(l.summary.overdueSince, istDate(day(-2)));
    assert.equal((await loanDoc(fine.loanId)).summary.overdue, false);
    const sent = await notes(late.c.uid, 'payment_overdue');
    assert.equal(sent.length, 1);
    assert.ok(!/\d{4}|₹/.test(sent[0].body), 'the push text carries no amounts');
    assert.equal(await jobs.markOverdue(), 0, 'idempotent: nothing left to flag');
    assert.equal((await notes(late.c.uid, 'payment_overdue')).length, 1, 'one reminder, not one per run');
    assert.equal(expect(await api('GET', `/api/loans/${late.loanId}`, { token: late.c.token }), 200).summary.overdue, true);

    // paying the overdue instalment re-derives the flag from the schedule
    const next = expect(await api('GET', `/api/admin/loans/${late.loanId}`, { token: uw.token }), 200).schedule.find((i) => i.paidPaise < i.duePaise);
    expect(await api('POST', `/api/admin/loans/${late.loanId}/payments`, { token: A.token, body: { amountPaise: next.duePaise, channel: 'upi', reference: manualRef() } }), 201);
    const after = await loanDoc(late.loanId);
    assert.equal(after.summary.overdue, after.summary.nextDueDate < istDate(new Date()));
  });

  await t.test('markOverdue: a closed loan is never flagged', async () => {
    const { loanId } = await active();
    const total = (await loanDoc(loanId)).quote.totalPayablePaise;
    expect(await api('POST', `/api/admin/loans/${loanId}/payments`, { token: A.token, body: { amountPaise: total, channel: 'bank_transfer', reference: manualRef() } }), 201);
    await jobs.markOverdue();
    const l = await loanDoc(loanId);
    assert.deepEqual([l.status, l.summary.overdue], ['CLOSED', false]);
  });

  await t.test('reviewSlaScan: alerts the office once for an application that has waited too long', async () => {
    const slow = await customer(uniq('js')); const slowLoan = await L.applied(h, slow, product.productId);
    const quick = await customer(uniq('jq')); const quickLoan = await L.applied(h, quick, product.productId);
    await db().doc(`loans/${slowLoan.loanId}`).update({ createdAt: new Date(Date.now() - (config.policy.reviewSlaHours + 1) * 3600e3) });
    assert.ok((await jobs.reviewSlaScan()) >= 1);
    assert.equal((await loanDoc(slowLoan.loanId)).slaNotified, true);
    assert.equal((await loanDoc(quickLoan.loanId)).slaNotified, false);
    const alerts = () => db().collection('admin_inbox').where('requestId', '==', slowLoan.loanId).where('type', '==', 'review_sla_breached').get();
    assert.equal((await alerts()).size, 1);
    assert.equal(await jobs.reviewSlaScan(), 0, 'idempotent');
    assert.equal((await alerts()).size, 1);
    // once decided, an application is no longer "waiting"
    const decided = await customer(uniq('jd')); const dl = await L.applied(h, decided, product.productId);
    await db().doc(`loans/${dl.loanId}`).update({ createdAt: new Date(Date.now() - 100 * 3600e3), status: 'REJECTED' });
    await jobs.reviewSlaScan();
    assert.equal((await loanDoc(dl.loanId)).slaNotified, false);
  });

  await t.test('purgeFiles: replaced documents are deleted from storage; a failing delete is retried, then parked', async () => {
    const c = await customer(uniq('jf')); const loan = await L.applied(h, c, product.productId);
    await L.submittedKyc(h, c, loan.loanId);
    expect(await api('POST', `/api/admin/loans/${loan.loanId}/return`, { token: uw.token, body: { fields: ['selfie'], reason: 'Photo is too dark' } }), 200);
    const v = expect(await api('GET', `/api/loans/${loan.loanId}`, { token: c.token }), 200).version;
    const fresh = await L.upload(h, c, loan.loanId, 'selfie', L.jpeg());
    expect(await api('POST', `/api/loans/${loan.loanId}/resubmit`, { token: c.token, body: { expectedVersion: v, documents: { selfie: { fileRef: fresh } } } }), 200);
    const docs = async () => (await db().collection('loan_documents').where('loanId', '==', loan.loanId).get()).docs.map((d) => d.data());
    const old = (await docs()).find((d) => d.state === 'superseded');
    assert.ok(old.purgePending && old.fileRef);
    const store = getFileStore();
    assert.ok(store.files.has(old.fileRef));

    // storage is down: retried, not lost
    const real = store.remove.bind(store);
    store.remove = async () => { throw new Error('storage unavailable'); };
    assert.equal(await jobs.purgeFiles(), 0);
    let again = (await docs()).find((d) => d.docId === old.docId);
    assert.deepEqual([again.purgePending, again.purgeAttempts, Boolean(again.fileRef)], [true, 1, true]);
    // storage is back
    store.remove = real;
    assert.ok((await jobs.purgeFiles()) >= 1);
    again = (await docs()).find((d) => d.docId === old.docId);
    assert.deepEqual([again.purgePending, again.fileRef, Boolean(again.purgedAt)], [false, null, true]);
    assert.ok(!store.files.has(old.fileRef), 'the object is gone');
    assert.equal((await docs()).filter((d) => d.state === 'submitted').length, 4, 'current documents are untouched');
    assert.equal(await jobs.purgeFiles(), 0, 'idempotent');

    // a file that can never be deleted is parked with an alert instead of being retried forever
    const stuck = (await docs()).find((d) => d.kind === 'pan');
    await db().doc(`loan_documents/${stuck.docId}`).update({ purgePending: true, purgeAttempts: 9 });
    store.remove = async () => { throw new Error('permanent failure'); };
    await jobs.purgeFiles();
    store.remove = real;
    const parked = (await docs()).find((d) => d.docId === stuck.docId);
    assert.deepEqual([parked.purgePending, parked.purgeFailed], [false, true]);
    assert.ok((await db().collection('admin_inbox').where('type', '==', 'file_purge_failed').get()).size >= 1);
  });

  await t.test('purgePii: after the retention period full identifiers are deleted; the rest of the record stays', async () => {
    const c = await customer(uniq('jp')); const loanId = await L.approvedLoan(h, A, c, product.productId);
    expect(await api('POST', `/api/loans/${loanId}/bank`, { token: c.token, body: L.BANK }), 200);
    const docsBefore = (await db().collection('loan_documents').where('loanId', '==', loanId).get()).size;
    expect(await api('POST', `/api/loans/${loanId}/cancel`, { token: c.token }), 200);
    const stored = await loanDoc(loanId);
    assert.ok(stored.piiPurgeAt === null && stored.piiPurged === false, 'no automatic purge by default (D-D)'); // the purge below is forced by setting a date

    assert.equal((await db().doc(`loan_pii/${loanId}`).get()).exists, true, 'kept during the retention period');
    expect(await api('GET', `/api/admin/loans/${loanId}/pii`, { token: uw.token }), 200);
    await jobs.purgePii();
    assert.equal((await loanDoc(loanId)).piiPurged, false, 'not due yet');

    await db().doc(`loans/${loanId}`).update({ piiPurgeAt: new Date(Date.now() - 1000) });
    assert.ok((await jobs.purgePii()) >= 1);
    const after = await loanDoc(loanId);
    assert.deepEqual([after.piiPurged, after.kyc, after.bank], [true, null, null]);
    assert.equal((await db().doc(`loan_pii/${loanId}`).get()).exists, false, 'the encrypted identifiers are gone');
    assert.equal(after.quote.totalPayablePaise, 1_300_000, 'the financial record remains');
    assert.equal(after.status, 'CANCELLED');
    const docs = (await db().collection('loan_documents').where('loanId', '==', loanId).get()).docs.map((d) => d.data());
    assert.equal(docs.length, docsBefore);
    assert.ok(docs.every((d) => d.purgePending === true), 'identity documents are queued for deletion');
    expect(await api('GET', `/api/admin/loans/${loanId}/pii`, { token: uw.token }), 410, 'PII_PURGED');
    assert.equal(await jobs.purgePii(), 0, 'idempotent');
    assert.ok((await db().collection('audit_events').where('type', '==', 'pii_purged').get()).docs.some((d) => d.data().meta.loanId === loanId));
    await jobs.purgeFiles();
    assert.ok((await db().collection('loan_documents').where('loanId', '==', loanId).get()).docs.every((d) => d.data().fileRef === null), 'and then the files themselves are deleted');
    const view = expect(await api('GET', `/api/loans/${loanId}`, { token: c.token }), 200);
    assert.equal(view.kyc, null);
    assert.equal(view.bank, null);
  });

  await t.test('purgePii: loans still in use, or reopened, are never purged', async () => {
    const { loanId } = await active();
    await jobs.purgePii();
    assert.equal((await loanDoc(loanId)).piiPurged === true, false, 'an ACTIVE loan keeps its data');
    const total = (await loanDoc(loanId)).quote.totalPayablePaise;
    const paid = expect(await api('POST', `/api/admin/loans/${loanId}/payments`, { token: A.token, body: { amountPaise: total, channel: 'bank_transfer', reference: manualRef() } }), 201);
    await db().doc(`loans/${loanId}`).update({ piiPurgeAt: new Date(Date.now() - 1000) });
    expect(await api('POST', `/api/admin/payments/${paid.paymentId}/reverse`, { token: A.token, body: { reason: 'Transfer was returned' } }), 200); // reopens: retention clock stops
    await jobs.purgePii();
    const l = await loanDoc(loanId);
    assert.deepEqual([l.status, l.piiPurged, l.piiPurgeAt], ['ACTIVE', false, null]);
    assert.equal((await db().doc(`loan_pii/${loanId}`).get()).exists, true);
  });

  await t.test('scheduler endpoint: secret required, unknown job refused, result reported', async () => {
    config.jobsSecret = 'job-secret-for-tests-0123456789abcdef';
    const call = (name, secret) => api('POST', `/internal/jobs/${name}`, { headers: secret ? { 'x-job-secret': secret } : {} });
    assert.equal((await call('markOverdue')).status, 401);
    assert.equal((await call('markOverdue', 'wrong-secret-wrong-secret-wrong-secret')).status, 401);
    assert.equal((await call('doesNotExist', config.jobsSecret)).status, 404);
    const ok = await call('reviewSlaScan', config.jobsSecret);
    assert.equal(ok.status, 200, ok.text);
    assert.equal(ok.body.job, 'reviewSlaScan');
    assert.equal(typeof ok.body.processed, 'number');
    config.jobsSecret = undefined;
    assert.equal((await call('markOverdue', 'x'.repeat(40))).status, 404, 'disabled without a configured secret');
  });
});
