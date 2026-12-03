// Loan lifecycle after payout (B8–B11): cooling-off exit, restructuring, top-up. Run via: npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq } = require('../helpers/emu');
const L = require('../helpers/loans');
const { sign, getGateway } = require('../../src/loans/gateway');

const ref = () => uniq('REF').toUpperCase().padEnd(12, 'X');
const utr = () => `U${Date.now()}${Math.random().toString(36).slice(2, 8)}`.toUpperCase();

test('lifecycle: cooling-off, restructure, top-up', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, db, config } = h;
  Object.assign(config, { devOtpBypass: true, payoutSeparation: true });
  Object.assign(config.policy, { otpResendCooldownSec: 0, otpMaxPerHour: 100000 });
  const gw = getGateway();
  const ops = require('../../src/ops/ops.service');
  const sa = await admin('super_admin');
  const A = await admin('admin', `lc-a-${uniq('x')}@loan-test.in`);
  const B = await admin('admin', `lc-b-${uniq('x')}@loan-test.in`);
  const C = await admin('admin', `lc-c-${uniq('x')}@loan-test.in`);
  const D = await admin('admin', `lc-d-${uniq('x')}@loan-test.in`);
  const sup = await admin('support');
  const product = await L.newProduct(h, A);

  async function active() {
    const c = await customer(uniq('lc'));
    const loanId = await L.signedLoan(h, C, c, product.productId, C);
    expect(await api('POST', `/api/admin/loans/${loanId}/disbursement/start`, { token: A.token, body: {} }), 200);
    expect(await api('POST', `/api/admin/loans/${loanId}/disbursement/confirm`, { token: B.token, body: { utr: utr(), amountPaise: 945_000 } }), 200);
    return { c, loanId };
  }
  const detail = async (loanId) => expect(await api('GET', `/api/admin/loans/${loanId}`, { token: sup.token }), 200);
  const pay = (loanId, amountPaise, who = A) => api('POST', `/api/admin/loans/${loanId}/payments`, { token: who.token, body: { amountPaise, channel: 'bank_transfer', reference: ref() } });
  const setPolicy = async (body) => { expect(await api('PUT', '/api/admin/config/lending-policy', { token: sa.token, body: { ...body, reason: 'test setup change' } }), 200); ops.resetCache(); };
  const instal = async (loanId) => (await db().collection(`loan_schedules/${loanId}/installments`).orderBy('n').get()).docs.map((d) => d.data());
  const heldFor = (loanId, days) => db().doc(`loans/${loanId}`).update({ 'disbursement.disbursedAt': new Date(Date.now() - days * 864e5) });
  const capture = async (order, amount) => {
    const p = gw.capture({ orderId: order.gatewayOrderId, amount });
    const body = JSON.stringify({ event: 'payment.captured', created_at: Math.floor(Date.now() / 1000), payload: { payment: { entity: { id: p.id, order_id: order.gatewayOrderId, amount, status: 'captured' } } } });
    const r = await fetch(`${h.base}/api/payments/webhook`, { method: 'POST', headers: { 'Content-Type': 'application/json', 'x-razorpay-event-id': uniq('evt_'), 'x-razorpay-signature': sign(config.payments.webhookSecret, Buffer.from(body)) }, body });
    return r.json();
  };

  await t.test('cooling-off: principal only on day one, one online payment closes the loan', async () => {
    const { c, loanId } = await active();
    const q = expect(await api('GET', `/api/loans/${loanId}/cooling-off`, { token: c.token }), 200);
    assert.deepEqual([q.principalPaise, q.interestPaise, q.payablePaise, q.daysHeld], [1_000_000, 0, 1_000_000, 0]);
    expect(await api('GET', `/api/loans/${loanId}/cooling-off`, { token: (await customer(uniq('other'))).token }), 404, 'NOT_FOUND');
    const order = expect(await api('POST', `/api/loans/${loanId}/cooling-off/order`, { token: c.token, body: {} }), 201);
    assert.equal(order.amountPaise, 1_000_000);
    assert.equal((await capture(order, 1_000_000)).applied, true);
    const d = (await detail(loanId)).loan;
    assert.equal(d.status, 'CLOSED');
    assert.equal(d.summary.outstandingPaise, 0);
    assert.equal((await db().doc(`loans/${loanId}`).get()).data().closedAs, 'cooling_off');
    expect(await api('GET', `/api/loans/${loanId}/cooling-off`, { token: c.token }), 409, 'LOAN_NOT_ACTIVE');
  });

  await t.test('cooling-off: interest for days held, office payment, window ended, switched off', async () => {
    const { c, loanId } = await active();
    await heldFor(loanId, 2); // ₹3,000 interest × 2 / 180 days = 3,333 paise
    const q = expect(await api('GET', `/api/admin/loans/${loanId}/cooling-off`, { token: sup.token }), 200);
    assert.deepEqual([q.interestPaise, q.payablePaise, q.daysHeld], [3_333, 1_003_333, 2]);
    expect(await api('POST', `/api/admin/loans/${loanId}/cooling-off`, { token: sup.token, body: { channel: 'upi', reference: ref() } }), 403, 'FORBIDDEN');
    const out = expect(await api('POST', `/api/admin/loans/${loanId}/cooling-off`, { token: A.token, body: { channel: 'upi', reference: ref() } }), 201);
    assert.deepEqual([out.closed, out.payablePaise], [true, 1_003_333]);
    assert.equal((await db().doc(`loans/${loanId}`).get()).data().closedAs, 'cooling_off');

    const late = await active();
    await heldFor(late.loanId, 10);
    expect(await api('GET', `/api/loans/${late.loanId}/cooling-off`, { token: late.c.token }), 409, 'COOLING_OFF_ENDED');
    const off = await active();
    await setPolicy({ coolingOff: { enabled: false } });
    expect(await api('GET', `/api/loans/${off.loanId}/cooling-off`, { token: off.c.token }), 409, 'COOLING_OFF_DISABLED');
    await setPolicy({ coolingOff: { enabled: true } });
    assert.ok(c);
  });

  await t.test('restructure: second approver, balance respread over a longer schedule, old open instalments retired', async () => {
    const { loanId } = await active();
    expect(await pay(loanId, 216_667), 201);
    const body = { extraInstalments: 3, reason: 'Customer lost income for two months' };
    expect(await api('POST', `/api/admin/loans/${loanId}/restructure`, { token: sup.token, body }), 403, 'FORBIDDEN');
    expect(await api('POST', `/api/admin/loans/${loanId}/restructure`, { token: A.token, body: { ...body, extraInstalments: 99 } }), 400, 'VALIDATION_ERROR');
    expect(await api('POST', `/api/admin/loans/${loanId}/restructure`, { token: A.token, body: { ...body, extraInstalments: 20 } }), 422, 'EXTENSION_TOO_LONG');
    const r = expect(await api('POST', `/api/admin/loans/${loanId}/restructure`, { token: A.token, body }), 201);
    expect(await api('POST', `/api/admin/loans/${loanId}/restructure`, { token: B.token, body }), 409, 'RESTRUCTURE_PENDING');
    expect(await api('POST', `/api/admin/restructures/${r.rstId}/decide`, { token: A.token, body: { approve: true, note: 'approved by me' } }), 403, 'FOUR_EYES');
    assert.equal(expect(await api('GET', '/api/admin/restructures?status=pending', { token: sup.token }), 200).restructures.some((x) => x.rstId === r.rstId), true);
    const done = expect(await api('POST', `/api/admin/restructures/${r.rstId}/decide`, { token: B.token, body: { approve: true, note: 'income proof seen' } }), 200);
    assert.deepEqual([done.status, done.balancePaise, done.newInstalments], ['approved', 1_083_333, 8]);
    expect(await api('POST', `/api/admin/restructures/${r.rstId}/decide`, { token: B.token, body: { approve: true, note: 'again please' } }), 409, 'ALREADY_DECIDED');

    const insts = await instal(loanId);
    assert.equal(insts.length, 14);
    assert.deepEqual(insts.slice(0, 6).map((i) => i.status), ['paid', 'restructured', 'restructured', 'restructured', 'restructured', 'restructured']);
    const fresh = insts.slice(6);
    assert.equal(fresh.reduce((s, i) => s + i.duePaise, 0), 1_083_333);
    assert.ok(fresh.every((i) => i.status === 'due' && i.dueDate >= insts[0].dueDate));
    const loan = (await detail(loanId)).loan;
    assert.deepEqual([loan.summary.outstandingPaise, loan.summary.overdue], [1_083_333, false]);
    // the next payment lands on the first new instalment
    expect(await pay(loanId, fresh[0].duePaise), 201);
    assert.equal((await instal(loanId))[6].status, 'paid');
    // only one restructure per loan by default
    expect(await api('POST', `/api/admin/loans/${loanId}/restructure`, { token: A.token, body }), 409, 'RESTRUCTURE_LIMIT');
  });

  await t.test('restructure: rejection frees the lock; open late fees are waived', async () => {
    const { loanId } = await active();
    const inst = (await db().collection(`loan_schedules/${loanId}/installments`).where('n', '==', 1).get()).docs[0];
    await inst.ref.update({ duePaise: 216_667 + 25_000, lateFeePaise: 25_000 });
    await db().doc(`loans/${loanId}`).update({ 'summary.outstandingPaise': 1_325_000 });
    const body = { extraInstalments: 2, reason: 'Hardship, documents attached' };
    const r1 = expect(await api('POST', `/api/admin/loans/${loanId}/restructure`, { token: A.token, body }), 201);
    expect(await api('POST', `/api/admin/restructures/${r1.rstId}/decide`, { token: B.token, body: { approve: false, note: 'not enough proof' } }), 200);
    const r2 = expect(await api('POST', `/api/admin/loans/${loanId}/restructure`, { token: A.token, body }), 201);
    const done = expect(await api('POST', `/api/admin/restructures/${r2.rstId}/decide`, { token: B.token, body: { approve: true, note: 'proof received' } }), 200);
    assert.equal(done.balancePaise, 1_300_000, 'the 25,000 late fee is not carried into the new schedule');
    expect(await api('POST', `/api/admin/loans/ln_${'0'.repeat(24)}/restructure`, { token: A.token, body }), 404, 'NOT_FOUND');
  });

  await t.test('top-up: eligibility, request, approval, payout by a different admin, schedule grows', async () => {
    const { c, loanId } = await active();
    const status = async () => expect(await api('GET', `/api/loans/${loanId}/top-up`, { token: c.token }), 200);
    assert.deepEqual([(await status()).eligible, (await status()).reason], [false, 'TOPUP_TOO_EARLY']);
    expect(await api('POST', `/api/loans/${loanId}/top-up`, { token: c.token, body: { amountPaise: 200_000 } }), 409, 'TOPUP_TOO_EARLY');
    expect(await pay(loanId, 433_334), 201); // two instalments
    assert.equal((await status()).eligible, true);
    expect(await api('POST', `/api/loans/${loanId}/top-up`, { token: c.token, body: { amountPaise: 1 } }), 422, 'AMOUNT_OUT_OF_RANGE');
    expect(await api('POST', `/api/loans/${loanId}/top-up`, { token: (await customer(uniq('x'))).token, body: { amountPaise: 200_000 } }), 404, 'NOT_FOUND');
    const req = expect(await api('POST', `/api/loans/${loanId}/top-up`, { token: c.token, body: { amountPaise: 200_000 } }), 201);
    expect(await api('POST', `/api/loans/${loanId}/top-up`, { token: c.token, body: { amountPaise: 200_000 } }), 409, 'TOPUP_PENDING');
    expect(await api('POST', `/api/admin/top-ups/${req.tupId}/disburse`, { token: D.token, body: { utr: utr(), amountPaise: 200_000 } }), 409, 'TOPUP_NOT_APPROVED');
    expect(await api('POST', `/api/admin/top-ups/${req.tupId}/decide`, { token: sup.token, body: { approve: true, note: 'fine to go' } }), 403, 'FORBIDDEN');
    const ok = expect(await api('POST', `/api/admin/top-ups/${req.tupId}/decide`, { token: A.token, body: { approve: true, note: 'good payment history' } }), 200);
    assert.deepEqual([ok.status, ok.interestPaise, ok.netPaise], ['approved', 40_000, 200_000]); // 3000 bps × 4/6 of ₹2,000
    expect(await api('POST', `/api/admin/top-ups/${req.tupId}/disburse`, { token: A.token, body: { utr: utr(), amountPaise: 200_000 } }), 403, 'SEPARATION_OF_DUTIES');
    expect(await api('POST', `/api/admin/top-ups/${req.tupId}/disburse`, { token: D.token, body: { utr: utr(), amountPaise: 199_999 } }), 422, 'AMOUNT_MISMATCH');
    const u = utr();
    const out = expect(await api('POST', `/api/admin/top-ups/${req.tupId}/disburse`, { token: D.token, body: { utr: u, amountPaise: 200_000 } }), 200);
    assert.deepEqual([out.status, out.outstandingPaise], ['disbursed', 866_666 + 240_000]);
    expect(await api('POST', `/api/admin/top-ups/${req.tupId}/disburse`, { token: D.token, body: { utr: utr(), amountPaise: 200_000 } }), 409, 'TOPUP_NOT_APPROVED');

    const insts = await instal(loanId);
    assert.deepEqual(insts.slice(2).map((i) => i.topUpPaise), [60_000, 60_000, 60_000, 60_000]);
    const loan = (await db().doc(`loans/${loanId}`).get()).data();
    assert.deepEqual([loan.topUpPrincipalPaise, loan.topUpInterestPaise, loan.topUpCount], [200_000, 40_000, 1]);
    assert.equal(expect(await api('GET', '/api/admin/top-ups?status=disbursed', { token: sup.token }), 200).topUps.some((x) => x.tupId === req.tupId), true);
    // the lock is free again: a second request is possible once the new position qualifies
    assert.equal((await status()).request.status, 'disbursed');
    assert.equal((await db().doc(`utr_index/${u}`).get()).exists, true);
  });

  await t.test('top-up: rejected, overdue customers blocked, switched off', async () => {
    const { c, loanId } = await active();
    expect(await pay(loanId, 433_334), 201);
    const req = expect(await api('POST', `/api/loans/${loanId}/top-up`, { token: c.token, body: { amountPaise: 150_000 } }), 201);
    expect(await api('POST', `/api/admin/top-ups/${req.tupId}/decide`, { token: A.token, body: { approve: false, note: 'policy limit reached' } }), 200);
    await db().doc(`loans/${loanId}`).update({ 'summary.overdue': true });
    expect(await api('POST', `/api/loans/${loanId}/top-up`, { token: c.token, body: { amountPaise: 150_000 } }), 409, 'LOAN_OVERDUE');
    await db().doc(`loans/${loanId}`).update({ 'summary.overdue': false });
    await setPolicy({ topUp: { enabled: false } });
    expect(await api('POST', `/api/loans/${loanId}/top-up`, { token: c.token, body: { amountPaise: 150_000 } }), 409, 'TOPUP_DISABLED');
    await setPolicy({ topUp: { enabled: true } });
  });
});
