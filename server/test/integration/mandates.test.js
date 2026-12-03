// Auto-debit mandates, debits and bounces (C6–C9), behind a fake provider. Run via: npm run test:emu
const crypto = require('node:crypto');
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq } = require('../helpers/emu');
const L = require('../helpers/loans');
const { FakeMandateProvider, setMandateProvider } = require('../../src/loans/mandate.provider');

const SECRET = 'mandate-secret-0123456789';
const ist = (offsetDays = 0) => new Date(Date.now() + 19800e3 + offsetDays * 864e5).toISOString().slice(0, 10);

test('mandates: register, activate, debit, success, bounce, pause', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, db, config } = h;
  Object.assign(config, { devOtpBypass: true });
  Object.assign(config.policy, { otpResendCooldownSec: 0, otpMaxPerHour: 100000 });
  const ops = require('../../src/ops/ops.service');
  const svc = require('../../src/loans/mandate.service');
  const sa = await admin('super_admin');
  const A = await admin('admin', `md-a-${uniq('x')}@loan-test.in`);
  const B = await admin('admin', `md-b-${uniq('x')}@loan-test.in`);
  const C = await admin('admin', `md-c-${uniq('x')}@loan-test.in`);
  const sup = await admin('support');
  const product = await L.newProduct(h, A);
  const fake = new FakeMandateProvider();
  t.after(() => { setMandateProvider(null); config.mandateWebhookSecret = undefined; });

  async function active() {
    const c = await customer(uniq('md'));
    const loanId = await L.signedLoan(h, C, c, product.productId, C);
    expect(await api('POST', `/api/admin/loans/${loanId}/disbursement/start`, { token: A.token, body: {} }), 200);
    expect(await api('POST', `/api/admin/loans/${loanId}/disbursement/confirm`, { token: B.token, body: { utr: `U${Date.now()}${Math.random().toString(36).slice(2, 8)}`.toUpperCase(), amountPaise: 945_000 } }), 200);
    return { c, loanId };
  }
  const makeDue = async (loanId, date = ist()) => {
    const i1 = (await db().collection(`loan_schedules/${loanId}/installments`).where('n', '==', 1).get()).docs[0];
    await i1.ref.update({ dueDate: date });
    await db().doc(`loans/${loanId}`).update({ 'summary.nextDueDate': date });
  };
  const callback = (payload, secret = SECRET) => {
    const raw = JSON.stringify(payload);
    return fetch(`${h.base}/api/mandates/callback`, { method: 'POST', headers: { 'Content-Type': 'application/json', 'x-signature': crypto.createHmac('sha256', secret).update(raw).digest('hex') }, body: raw }).then(async (r) => ({ status: r.status, body: await r.json() }));
  };
  const evt = (event, extra) => ({ eventId: uniq('evt_'), event, ...extra });
  const registered = async (c, loanId) => {
    const m = expect(await api('POST', `/api/loans/${loanId}/mandate`, { token: c.token, body: { consent: true } }), 201);
    const providerRef = fake.registered.at(-1).providerRef;
    assert.equal((await callback(evt('mandate.active', { mandateRef: providerRef }))).status, 200);
    return { ...m, providerRef };
  };
  const debitOf = async (loanId) => (await db().collection('mandate_debits').where('loanId', '==', loanId).get()).docs.map((d) => d.data());

  await t.test('no provider configured: registering says so instead of pretending', async () => {
    const { c, loanId } = await active();
    expect(await api('POST', `/api/loans/${loanId}/mandate`, { token: c.token, body: { consent: true } }), 503, 'MANDATE_UNAVAILABLE');
    assert.equal((await db().collection('mandates').where('loanId', '==', loanId).get()).size, 1);
    assert.equal((await db().collection('mandates').where('loanId', '==', loanId).get()).docs[0].data().status, 'failed');
    assert.equal((await db().doc(`mandate_locks/${loanId}`).get()).exists, false, 'a failed request does not hold the lock');
    setMandateProvider(fake);
  });

  await t.test('register needs explicit consent, one live mandate per loan, owner only', async () => {
    const { c, loanId } = await active();
    expect(await api('POST', `/api/loans/${loanId}/mandate`, { token: c.token, body: {} }), 400, 'VALIDATION_ERROR');
    expect(await api('POST', `/api/loans/${loanId}/mandate`, { token: c.token, body: { consent: false } }), 400, 'VALIDATION_ERROR');
    expect(await api('POST', `/api/loans/${loanId}/mandate`, { token: (await customer(uniq('o'))).token, body: { consent: true } }), 404, 'NOT_FOUND');
    const m = expect(await api('POST', `/api/loans/${loanId}/mandate`, { token: c.token, body: { consent: true } }), 201);
    assert.deepEqual([m.status, m.maxAmountPaise, m.startDate], ['pending', 216_667 + 50_000, ist()]);
    assert.ok(!JSON.stringify(m).includes('fm_'), 'the provider reference stays on the server');
    expect(await api('POST', `/api/loans/${loanId}/mandate`, { token: c.token, body: { consent: true } }), 409, 'MANDATE_EXISTS');
    const got = expect(await api('GET', `/api/loans/${loanId}/mandate`, { token: c.token }), 200);
    assert.equal(got.mandate.mndId, m.mndId);
    expect(await api('GET', `/api/loans/${loanId}/mandate`, { token: (await customer(uniq('o'))).token }), 404, 'NOT_FOUND');
    // the provider refuses: the request fails cleanly and can be retried
    expect(await api('POST', `/api/loans/${loanId}/mandate/cancel`, { token: c.token, body: {} }), 200);
    fake.failNext = Object.assign(new Error('vendor down'), { code: 'VENDOR_DOWN' });
    expect(await api('POST', `/api/loans/${loanId}/mandate`, { token: c.token, body: { consent: true } }), 502, 'MANDATE_UNAVAILABLE');
    expect(await api('POST', `/api/loans/${loanId}/mandate`, { token: c.token, body: { consent: true } }), 201);
  });

  await t.test('callbacks: off without a secret, signed, each event once, unknown references parked', async () => {
    const { c, loanId } = await active();
    const m = expect(await api('POST', `/api/loans/${loanId}/mandate`, { token: c.token, body: { consent: true } }), 201);
    const providerRef = fake.registered.at(-1).providerRef;
    assert.equal((await callback(evt('mandate.active', { mandateRef: providerRef }))).status, 404, 'no secret configured');
    config.mandateWebhookSecret = SECRET;
    assert.equal((await callback(evt('mandate.active', { mandateRef: providerRef }), 'wrong-secret-0123456789')).status, 401);
    assert.equal((await callback({ eventId: 'x', event: 'nope' })).status, 400);
    const e = evt('mandate.active', { mandateRef: providerRef });
    assert.equal((await callback(e)).body.applied, true);
    assert.equal((await callback(e)).body.duplicate, true);
    assert.equal(expect(await api('GET', `/api/loans/${loanId}/mandate`, { token: c.token }), 200).mandate.status, 'active');
    assert.equal((await db().collection(`users/${c.uid}/notifications`).where('type', '==', 'mandate_active').get()).size, 1);
    assert.equal((await callback(evt('mandate.active', { mandateRef: 'fm_unknown_ref' }))).body.parked, true);
    assert.equal((await callback(evt('mandate.active', { mandateRef: providerRef }))).body.ignored, true, 'already active');
    // the bank cancels it on their side
    assert.equal((await callback(evt('mandate.cancelled', { mandateRef: providerRef, reason: 'ACCOUNT_CLOSED' }))).body.applied, true);
    assert.equal((await db().doc(`mandates/${m.mndId}`).get()).data().status, 'cancelled');
    assert.equal((await db().doc(`mandate_locks/${loanId}`).get()).exists, false);
  });

  await t.test('a due instalment is debited once a day; success becomes a normal payment, exactly once', async () => {
    const { c, loanId } = await active();
    const m = await registered(c, loanId);
    assert.equal(await svc.presentForLoan(loanId), null, 'nothing is due yet');
    expect(await api('POST', `/api/admin/loans/${loanId}/mandate/debit`, { token: A.token, body: {} }), 409, 'NO_DEBIT_DUE');
    await makeDue(loanId);
    expect(await api('POST', `/api/admin/loans/${loanId}/mandate/debit`, { token: sup.token, body: {} }), 403, 'FORBIDDEN');
    const out = expect(await api('POST', `/api/admin/loans/${loanId}/mandate/debit`, { token: A.token, body: {} }), 201);
    assert.deepEqual([out.n, out.amountPaise, out.status], [1, 216_667, 'presented']);
    assert.equal(fake.debits.at(-1).amountPaise, 216_667);
    expect(await api('POST', `/api/admin/loans/${loanId}/mandate/debit`, { token: A.token, body: {} }), 409, 'NO_DEBIT_DUE');
    assert.equal((await debitOf(loanId)).length, 1);
    const ref = fake.debits.at(-1).providerDebitRef;

    assert.equal((await callback(evt('debit.success', { debitRef: ref, amountPaise: 1 }))).body.parked, true, 'a different amount is not applied');
    assert.equal((await debitOf(loanId))[0].status, 'needs_review');
    assert.equal((await db().collection('loan_payments').where('loanId', '==', loanId).get()).size, 0);

    // a fresh loan for the clean path
    const x = await active();
    await registered(x.c, x.loanId);
    await makeDue(x.loanId);
    await svc.presentForLoan(x.loanId);
    const ref2 = fake.debits.at(-1).providerDebitRef;
    const ok = evt('debit.success', { debitRef: ref2, amountPaise: 216_667 });
    assert.equal((await callback(ok)).body.applied, true);
    assert.equal((await callback(ok)).body.duplicate, true);
    assert.equal((await callback(evt('debit.success', { debitRef: ref2 }))).body.ignored, true, 'the same debit under another event id');
    const pays = (await db().collection('loan_payments').where('loanId', '==', x.loanId).get()).docs.map((d) => d.data());
    assert.deepEqual(pays.map((p) => [p.channel, p.amountPaise, p.reference]), [['nach', 216_667, ref2]]);
    assert.equal(expect(await api('GET', `/api/admin/loans/${x.loanId}`, { token: sup.token }), 200).loan.summary.paidPaise, 216_667);
    assert.equal(expect(await api('GET', `/api/loans/${x.loanId}/mandate`, { token: x.c.token }), 200).debits[0].status, 'success');
    assert.ok(m.providerRef);
  });

  await t.test('a collected debit the loan cannot use is parked for staff', async () => {
    const { c, loanId } = await active();
    await registered(c, loanId);
    await makeDue(loanId);
    await svc.presentForLoan(loanId);
    const ref = fake.debits.at(-1).providerDebitRef;
    // the office takes the whole balance before the bank's result arrives
    expect(await api('POST', `/api/admin/loans/${loanId}/payments`, { token: A.token, body: { amountPaise: 1_300_000, channel: 'bank_transfer', reference: uniq('FULL').toUpperCase().padEnd(10, 'X') } }), 201);
    assert.equal((await callback(evt('debit.success', { debitRef: ref, amountPaise: 216_667 }))).body.parked, true);
    const d = (await debitOf(loanId))[0];
    assert.deepEqual([d.status, d.reason], ['needs_review', 'LOAN_NOT_ACTIVE']);
    assert.equal(expect(await api('GET', `/api/admin/mandate-debits?status=needs_review&loanId=${loanId}`, { token: sup.token }), 200).debits.length, 1);
  });

  await t.test('bounces: counted, fee added, the mandate pauses after the limit and is left alone', async () => {
    expect(await api('PUT', '/api/admin/config/lending-policy', { token: sa.token, body: { nach: { maxBounces: 2, bounceFeePaise: 10_000 }, reason: 'test setup change' } }), 200);
    ops.resetCache();
    const { c, loanId } = await active();
    const m = await registered(c, loanId);
    await makeDue(loanId);
    await svc.presentForLoan(loanId);
    const r1 = fake.debits.at(-1).providerDebitRef;
    const b1 = evt('debit.bounced', { debitRef: r1, reason: 'INSUFFICIENT_FUNDS' });
    assert.deepEqual([(await callback(b1)).body.applied, (await callback(b1)).body.duplicate], [true, true]);
    let inst = (await db().doc(`loan_schedules/${loanId}/installments/1`).get()).data();
    assert.deepEqual([inst.duePaise, inst.bounceFeePaise], [216_667 + 10_000, 10_000]);
    assert.equal((await db().doc(`loans/${loanId}`).get()).data().summary.outstandingPaise, 1_300_000 + 10_000);
    assert.deepEqual([(await db().doc(`mandates/${m.mndId}`).get()).data().status, (await db().doc(`mandates/${m.mndId}`).get()).data().bounceCount], ['active', 1]);
    assert.equal((await db().collection(`users/${c.uid}/notifications`).where('type', '==', 'debit_bounced').get()).size, 1);
    assert.equal(await svc.presentForLoan(loanId), null, 'one attempt per instalment per day');

    const tomorrow = new Date(Date.now() + 864e5);
    const second = await svc.presentForLoan(loanId, tomorrow);
    assert.equal(second.amountPaise, 226_667, 'the fee is part of what is owed');
    const out = await callback(evt('debit.bounced', { debitRef: fake.debits.at(-1).providerDebitRef, reason: 'INSUFFICIENT_FUNDS' }));
    assert.equal(out.body.paused, true);
    assert.deepEqual([(await db().doc(`mandates/${m.mndId}`).get()).data().status, (await db().doc(`mandates/${m.mndId}`).get()).data().reason], ['paused', 'TOO_MANY_BOUNCES']);
    assert.equal(await svc.presentForLoan(loanId, new Date(Date.now() + 2 * 864e5)), null, 'a paused mandate is not debited');
    inst = (await db().doc(`loan_schedules/${loanId}/installments/1`).get()).data();
    assert.equal(inst.bounceFeePaise, 20_000);
    // staff cancel the paused mandate; it needs a reason
    expect(await api('POST', `/api/admin/mandates/${m.mndId}/cancel`, { token: sup.token, body: { reason: 'Customer asked us to stop' } }), 403, 'FORBIDDEN');
    expect(await api('POST', `/api/admin/mandates/${m.mndId}/cancel`, { token: A.token, body: { reason: 'x' } }), 400, 'VALIDATION_ERROR');
    expect(await api('POST', `/api/admin/mandates/${m.mndId}/cancel`, { token: A.token, body: { reason: 'Customer asked us to stop' } }), 200);
    expect(await api('POST', `/api/admin/mandates/${m.mndId}/cancel`, { token: A.token, body: { reason: 'Customer asked us to stop' } }), 409, 'MANDATE_NOT_LIVE');
    assert.ok(fake.cancelled.some((x) => x.providerRef === m.providerRef));
    const listed = expect(await api('GET', `/api/admin/mandates?loanId=${loanId}`, { token: sup.token }), 200).mandates;
    assert.deepEqual(listed.map((x) => x.status), ['cancelled']);
    expect(await api('PUT', '/api/admin/config/lending-policy', { token: sa.token, body: { nach: { maxBounces: 3, bounceFeePaise: 0 }, reason: 'test setup reset' } }), 200);
    ops.resetCache();
  });

  await t.test('the daily job debits every active mandate that is due', async () => {
    const one = await active();
    const two = await active();
    await registered(one.c, one.loanId);
    await registered(two.c, two.loanId);
    await makeDue(one.loanId);
    const before = fake.debits.length;
    assert.ok((await svc.presentDueDebits()) >= 1);
    assert.equal(fake.debits.length - before >= 1, true);
    assert.equal((await debitOf(one.loanId)).length, 1);
    assert.equal((await debitOf(two.loanId)).length, 0, 'not due: not debited');
    // a vendor error is not a bounce: recorded, retried tomorrow
    await makeDue(two.loanId);
    fake.failNext = Object.assign(new Error('timeout'), { code: 'TIMEOUT' });
    await svc.presentForLoan(two.loanId);
    assert.deepEqual([(await debitOf(two.loanId))[0].status, (await debitOf(two.loanId))[0].reason], ['failed', 'TIMEOUT']);
    assert.equal((await svc.presentForLoan(two.loanId, new Date(Date.now() + 864e5))).status, 'presented');
  });
});
