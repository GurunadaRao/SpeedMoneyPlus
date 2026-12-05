// Phase 8: two-step disbursement, separation of duties, UTR uniqueness, schedule creation. Run via: npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq, idem } = require('../helpers/emu');
const L = require('../helpers/loans');
const { buildSchedule } = require('../../src/finance');
const { istDate } = require('../../src/loans/common');

const utr = () => `HDFCR5${Date.now().toString().slice(-8)}${Math.random().toString(36).slice(2, 6).toUpperCase()}`;

test('loan disbursement', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, db, config } = h;
  config.payoutSeparation = true; // these tests exercise the optional four-eyes rule (the default is off)
  const A = await admin('admin', `dis-a-${uniq('x')}@loan-test.in`); // starts payouts
  const B = await admin('admin', `dis-b-${uniq('x')}@loan-test.in`); // confirms payouts
  const C = await admin('admin', `dis-c-${uniq('x')}@loan-test.in`); // verifies bank details
  const uw = await admin('underwriter');
  const sup = await admin('support');
  const product = await L.newProduct(h, A);

  const start = (loanId, who = A) => api('POST', `/api/admin/loans/${loanId}/disbursement/start`, { token: who.token, body: {} });
  const confirm = (loanId, who = B, body = {}, headers) => api('POST', `/api/admin/loans/${loanId}/disbursement/confirm`, { token: who.token, body: { utr: utr(), amountPaise: 945_000, ...body }, headers });
  const ready = async (over) => { const c = await customer(uniq('dc'), over); return { c, loanId: await L.signedLoan(h, C, c, product.productId, C) }; };
  const detail = async (loanId, who = uw) => expect(await api('GET', `/api/admin/loans/${loanId}`, { token: who.token }), 200);

  await t.test('start: permission and readiness', async () => {
    const c = await customer(uniq('ds'));
    const unsigned = await L.bankVerifiedLoan(h, A, c, product.productId, C);
    for (const who of [uw, sup]) expect(await start(unsigned, who), 403, 'FORBIDDEN'); // underwriters and support cannot move money
    expect(await api('POST', `/api/admin/loans/${unsigned}/disbursement/start`, { token: c.token, body: {} }), 403, 'FORBIDDEN');
    expect(await api('POST', `/api/admin/loans/${unsigned}/disbursement/start`, { body: {} }), 401);
    expect(await start(unsigned), 409, 'DISBURSEMENT_NOT_READY'); // not signed yet
    const noBank = await L.approvedLoan(h, A, await customer(uniq('dn')), product.productId);
    expect(await start(noBank), 409, 'DISBURSEMENT_NOT_READY');
    expect(await start(`ln_${'0'.repeat(24)}`), 404, 'NOT_FOUND');
    expect(await start('nope'), 404, 'NOT_FOUND');

    const { loanId } = await ready();
    const out = expect(await start(loanId), 200);
    assert.equal(out.loan.disbursement.startedBy, A.adminId);
    assert.equal(out.loan.status, 'APPROVED', 'starting does not move money');
    expect(await start(loanId), 409, 'ALREADY_STARTED');
    expect(await start(loanId, B), 409, 'ALREADY_STARTED');
  });

  await t.test('confirm: needs a started payout and a different person; refuses wrong amounts and bad UTRs', async () => {
    const { c, loanId } = await ready();
    expect(await confirm(loanId), 409, 'NOT_STARTED');
    expect(await start(loanId), 200);
    expect(await confirm(loanId, A), 403, 'SEPARATION_OF_DUTIES'); // the starter cannot confirm
    expect(await confirm(loanId, C), 403, 'SEPARATION_OF_DUTIES'); // the bank verifier cannot confirm
    expect(await confirm(loanId, uw), 403, 'FORBIDDEN');
    expect(await confirm(loanId, B, { amountPaise: 1_000_000 }), 422, 'AMOUNT_MISMATCH'); // the principal, not the net payout
    expect(await confirm(loanId, B, { amountPaise: 944_999 }), 422, 'AMOUNT_MISMATCH');
    for (const bad of [{ utr: 'SHORT' }, { utr: 'HDFC-R5-2026121000123' }, { utr: 'X'.repeat(31) }, { amountPaise: 945_000.5 }, { amountPaise: '945000' }, { extra: 1 }, { remarks: 'x'.repeat(201) }]) {
      assert.equal((await confirm(loanId, B, bad)).status, 400, JSON.stringify(bad));
    }
    assert.equal((await detail(loanId)).loan.status, 'APPROVED', 'nothing moved');
    assert.equal((await db().collection(`loan_schedules/${loanId}/installments`).get()).size, 0, 'no schedule yet');
    assert.equal((await api('GET', `/api/loans/${loanId}`, { token: c.token })).body.disbursement, undefined, 'the customer sees nothing until money moves');
  });

  await t.test('confirm: moves the loan to ACTIVE and creates the schedule atomically', async () => {
    const { c, loanId } = await ready();
    expect(await start(loanId), 200);
    const U = utr().toLowerCase(); // normalised to upper case
    const H = idem();
    const before = Date.now();
    const out = expect(await confirm(loanId, B, { utr: U, remarks: 'Paid via IMPS' }, H), 200);
    assert.equal(out.loan.status, 'ACTIVE');
    assert.deepEqual([out.loan.disbursement.confirmedBy, out.loan.disbursement.startedBy, out.loan.disbursement.utr], [B.adminId, A.adminId, U.toUpperCase()]);
    assert.equal(out.loan.disbursement.amountPaise, 945_000);

    // on the EMI day the customer signed for (read from the loan: the office's day may change while tests run in parallel)
    const plan = (await db().doc(`loans/${loanId}`).get()).data().emiPlan;
    assert.deepEqual([plan.start, plan.days.length], ['next_month', 1]);
    const expected = buildSchedule(istDate(new Date(before)), 'monthly', [216667, 216667, 216667, 216667, 216666, 216666], plan);
    assert.deepEqual(out.schedule.map((i) => [i.n, i.dueDate, i.duePaise, i.paidPaise, i.status]), expected.map((i) => [i.n, i.dueDate, i.duePaise, 0, 'due']));
    assert.equal(out.schedule.reduce((s, i) => s + i.duePaise, 0), 1_300_000, 'the schedule adds up to the total payable');
    assert.deepEqual([out.loan.summary.outstandingPaise, out.loan.summary.paidPaise, out.loan.summary.nextDueDate, out.loan.summary.overdue, out.loan.summary.instalmentCount], [1_300_000, 0, expected[0].dueDate, false, 6]);

    const view = (await api('GET', `/api/loans/${loanId}`, { token: c.token })).body;
    assert.equal(view.status, 'ACTIVE');
    assert.deepEqual(Object.keys(view.disbursement).sort(), ['amountPaise', 'disbursedAt'], 'the customer sees when and how much, not who or the UTR');
    assert.equal(view.summary.outstandingPaise, 1_300_000);
    assert.equal((await db().doc(`lending_profiles/${c.uid}`).get()).data().activeLoanId, loanId, 'still one open loan');
    assert.equal((await db().collection(`users/${c.uid}/notifications`).where('type', '==', 'loan_disbursed').get()).size, 1);
    const events = (await api('GET', `/api/loans/${loanId}/timeline`, { token: c.token })).body.events.map((e) => e.type);
    assert.ok(events.includes('disbursed'));
    const audits = (await db().collection('audit_events').get()).docs.map((d) => d.data()).filter((a) => a.meta.loanId === loanId);
    assert.ok(['disbursement_started', 'disbursement_confirmed'].every((t2) => audits.some((a) => a.type === t2)));
    L.assertNoLeak(audits);

    assert.equal(expect(await confirm(loanId, B, { utr: U, remarks: 'Paid via IMPS' }, H), 200).loan.status, 'ACTIVE', 'a retry with the same key replays');
    expect(await confirm(loanId, B), 409, 'ILLEGAL_TRANSITION'); // a second payout is impossible
    assert.equal((await db().collection(`loan_schedules/${loanId}/installments`).get()).size, 6);
    expect(await api('POST', `/api/loans/${loanId}/cancel`, { token: c.token }), 409, 'CANNOT_CANCEL');
    expect(await api('POST', `/api/admin/loans/${loanId}/reject`, { token: uw.token, body: { remarks: 'Too late to reject' } }), 409, 'ILLEGAL_TRANSITION');
  });

  await t.test('a UTR can be used for one loan only, and a refused payout changes nothing', async () => {
    const one = await ready(); const two = await ready();
    expect(await start(one.loanId), 200); expect(await start(two.loanId), 200);
    const U = utr();
    expect(await confirm(one.loanId, B, { utr: U }), 200);
    expect(await confirm(two.loanId, B, { utr: U }), 409, 'UTR_ALREADY_USED');
    const d = await detail(two.loanId);
    assert.equal(d.loan.status, 'APPROVED');
    assert.equal(d.schedule.length, 0);
    assert.equal((await db().doc(`utr_index/${U}`).get()).data().loanId, one.loanId);
    expect(await confirm(two.loanId, B), 200); // a different UTR works
  });

  await t.test('two confirmers racing: exactly one payout and one schedule', async () => {
    const { loanId } = await ready();
    expect(await start(loanId), 200);
    const D = await admin('admin', `dis-d-${uniq('x')}@loan-test.in`);
    const rs = await Promise.all([confirm(loanId, B), confirm(loanId, D), confirm(loanId, B, {}, idem())]);
    assert.equal(rs.filter((r) => r.status === 200).length, 1, rs.map((r) => r.text).join(' | '));
    assert.ok(rs.filter((r) => r.status !== 200).every((r) => r.status === 409), rs.map((r) => r.text).join(' | '));
    assert.equal((await db().collection(`loan_schedules/${loanId}/installments`).get()).size, 6);
    assert.equal((await db().collection('audit_events').where('type', '==', 'disbursement_confirmed').get()).docs.filter((x) => x.data().meta.loanId === loanId).length, 1);
  });

  await t.test('biweekly loans: twice the instalments, on the office\'s two EMI days of every month', async () => {
    const c = await customer(uniq('db'));
    const loanId = await L.signedLoan(h, C, c, product.productId, C, { frequency: 'biweekly' });
    const plan = (await db().doc(`loans/${loanId}`).get()).data().emiPlan;
    assert.equal(plan.days.length, 2);
    expect(await start(loanId), 200);
    const out = expect(await confirm(loanId), 200);
    assert.equal(out.schedule.length, 12);
    const [d1, d2] = [...plan.days].sort((a, b) => a - b);
    const dayOf = (iso) => Number(iso.slice(8, 10));
    out.schedule.forEach((i, k) => assert.equal(dayOf(i.dueDate), k % 2 === 0 ? d1 : d2, i.dueDate)); // next month: d1, d2, d1, d2…
    const months = new Set(out.schedule.map((i) => i.dueDate.slice(0, 7)));
    assert.equal(months.size, 6, 'two EMIs in each of six months');
    assert.equal(out.schedule.reduce((s, i) => s + i.duePaise, 0), 1_300_000);
  });

  await t.test('with separation of duties off (the documented default), one admin can start and confirm', async () => {
    config.payoutSeparation = false;
    t.after(() => { config.payoutSeparation = true; });
    const { loanId } = await ready();
    expect(await start(loanId), 200);
    const out = expect(await confirm(loanId, A), 200); // the same admin who started it, and the schedule is created as usual
    assert.equal(out.loan.status, 'ACTIVE');
    assert.equal(out.schedule.length, 6);
    assert.equal(out.loan.disbursement.startedBy, out.loan.disbursement.confirmedBy);
    config.payoutSeparation = true;
  });

  await t.test('a started payout blocks rejection; nothing before start is blocked', async () => {
    const { loanId } = await ready();
    expect(await start(loanId), 200);
    expect(await api('POST', `/api/admin/loans/${loanId}/reject`, { token: uw.token, body: { remarks: 'Changed our mind' } }), 409, 'DISBURSEMENT_IN_PROGRESS');
  });

  await t.test('payout proof: with the confirm or later, once per loan; the owner sees it, nobody else', async () => {
    const { getFileStore } = require('../../src/loans/filestore');
    const signProof = (loanId, body = { mime: 'image/png', sizeBytes: 20 }, who = B) => api('POST', `/api/admin/loans/${loanId}/disbursement/proof/sign`, { token: who.token, body });
    const custLink = (loanId, c) => api('GET', `/api/loans/${loanId}/disbursement/proof`, { token: c.token });

    const { c, loanId } = await ready();
    expect(await signProof(loanId), 409, 'NOT_STARTED'); // before the payout starts
    expect(await start(loanId), 200);
    for (const who of [uw, sup]) expect(await signProof(loanId, undefined, who), 403, 'FORBIDDEN');
    expect(await signProof(loanId, { mime: 'image/gif', sizeBytes: 20 }), 400, 'VALIDATION_ERROR');
    expect(await signProof(loanId, { mime: 'image/png', sizeBytes: 6 * 1024 * 1024 }), 422, 'FILE_TOO_LARGE');
    const s = expect(await signProof(loanId), 201);
    assert.match(s.fileRef, new RegExp(`^payout/${loanId}_disbursement_\\d{8}T\\d{6}Z_[a-f0-9]{32}$`));
    expect(await confirm(loanId, B, { proofFileRef: s.fileRef }), 422, 'FILE_NOT_UPLOADED');
    expect(await confirm(loanId, B, { proofFileRef: `payout/ln_${'0'.repeat(24)}_20260101T000000Z_${'a'.repeat(32)}` }), 422, 'INVALID_FILE_REF');
    await getFileStore().put(s.fileRef, Buffer.from('GIF89a not allowed'));
    expect(await confirm(loanId, B, { proofFileRef: s.fileRef }), 422, 'UNSUPPORTED_FILE_TYPE');
    assert.equal((await detail(loanId)).loan.status, 'APPROVED', 'a refused proof leaves the payout unconfirmed');

    await getFileStore().put(s.fileRef, L.png());
    const out = expect(await confirm(loanId, B, { proofFileRef: s.fileRef }), 200);
    assert.equal(out.loan.status, 'ACTIVE');
    assert.deepEqual(Object.keys(out.loan.disbursement.proof).sort(), ['mime', 'sizeBytes', 'uploadedAt', 'uploadedBy'], 'no storage details leave the server');
    assert.deepEqual([out.loan.disbursement.proof.mime, out.loan.disbursement.proof.uploadedBy], ['image/png', B.adminId]);
    expect(await signProof(loanId), 409, 'PROOF_ALREADY_ADDED');

    const mine = expect(await api('GET', `/api/loans/${loanId}`, { token: c.token }), 200);
    assert.deepEqual(Object.keys(mine.disbursement.proof).sort(), ['mime', 'uploadedAt']);
    const link = expect(await custLink(loanId, c), 200);
    assert.deepEqual([link.mime, typeof link.url, link.expiresInSec], ['image/png', 'string', 120]);
    expect(await custLink(loanId, await customer(uniq('dp'))), 404, 'NOT_FOUND');
    expect(await api('GET', `/api/admin/loans/${loanId}/disbursement/proof`, { token: uw.token }), 200);
    const views = await db().collection('audit_events').where('type', '==', 'payout_proof_viewed').where('uid', '==', uw.adminId).get();
    assert.ok(views.docs.some((d) => d.data().meta.loanId === loanId), 'staff views are audited');

    // A loan paid out without proof gets it afterwards; the customer is told.
    const { c: c2, loanId: later } = await ready();
    expect(await start(later), 200);
    expect(await confirm(later), 200);
    expect(await custLink(later, c2), 404, 'NO_PROOF');
    const attach = (body, who = A) => api('POST', `/api/admin/loans/${later}/disbursement/proof`, { token: who.token, body });
    const s2 = expect(await signProof(later), 201);
    expect(await attach({ fileRef: s.fileRef }), 422, 'INVALID_FILE_REF'); // another loan's file
    await getFileStore().put(s2.fileRef, L.pdf());
    expect(await attach({ fileRef: s2.fileRef }, uw), 403, 'FORBIDDEN');
    assert.equal(expect(await attach({ fileRef: s2.fileRef }), 200).loan.disbursement.proof.mime, 'application/pdf');
    expect(await attach({ fileRef: s2.fileRef }), 409, 'PROOF_ALREADY_ADDED');
    expect(await custLink(later, c2), 200);
    const told = await db().collection(`users/${c2.uid}/notifications`).where('type', '==', 'payout_proof_added').get();
    assert.equal(told.size, 1);
  });
});
