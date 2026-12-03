// Phase 4 M11–M14: late fees, foreclosure, waivers / write-offs (four eyes), refunds. Run via: npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq } = require('../helpers/emu');
const L = require('../helpers/loans');
const { sign, getGateway } = require('../../src/loans/gateway');

const ref = () => uniq('REF').toUpperCase().padEnd(12, 'X');

test('adjustments: late fees, foreclosure, waivers, refunds', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, db, config } = h;
  Object.assign(config, { devOtpBypass: true });
  Object.assign(config.policy, { otpResendCooldownSec: 0, otpMaxPerHour: 100000 });
  const gw = getGateway();
  const ops = require('../../src/ops/ops.service');
  const jobs = require('../../src/jobs');
  const sa = await admin('super_admin');
  const A = await admin('admin', `adj-a-${uniq('x')}@loan-test.in`);
  const B = await admin('admin', `adj-b-${uniq('x')}@loan-test.in`);
  const C = await admin('admin', `adj-c-${uniq('x')}@loan-test.in`);
  const uw = await admin('underwriter');
  const sup = await admin('support');
  const product = await L.newProduct(h, A);

  async function active() {
    const c = await customer(uniq('adj'));
    const loanId = await L.signedLoan(h, C, c, product.productId, C);
    expect(await api('POST', `/api/admin/loans/${loanId}/disbursement/start`, { token: A.token, body: {} }), 200);
    expect(await api('POST', `/api/admin/loans/${loanId}/disbursement/confirm`, { token: B.token, body: { utr: `U${Date.now()}${Math.random().toString(36).slice(2, 8)}`.toUpperCase(), amountPaise: 945_000 } }), 200);
    return { c, loanId };
  }
  const detail = async (loanId) => expect(await api('GET', `/api/admin/loans/${loanId}`, { token: uw.token }), 200);
  const pay = (loanId, amountPaise, who = A) => api('POST', `/api/admin/loans/${loanId}/payments`, { token: who.token, body: { amountPaise, channel: 'bank_transfer', reference: ref() } });
  const policy = (body, who = sa) => api('PUT', '/api/admin/config/lending-policy', { token: who.token, body });
  const setPolicy = async (body) => { expect(await policy({ ...body, reason: 'test setup change' }), 200); ops.resetCache(); };
  const hook = (payload, eventId = uniq('evt_')) => {
    const body = JSON.stringify(payload);
    return fetch(`${h.base}/api/payments/webhook`, { method: 'POST', headers: { 'Content-Type': 'application/json', 'x-razorpay-event-id': eventId, 'x-razorpay-signature': sign(config.payments.webhookSecret, Buffer.from(body)) }, body }).then(async (r) => ({ status: r.status, body: await r.json() }));
  };
  const capture = (order, amount) => {
    const p = gw.capture({ orderId: order.gatewayOrderId, amount });
    return { p, res: hook({ event: 'payment.captured', created_at: Math.floor(Date.now() / 1000), payload: { payment: { entity: { id: p.id, order_id: order.gatewayOrderId, amount, status: 'captured' } } } }) };
  };
  const instal = async (loanId) => (await db().collection(`loan_schedules/${loanId}/installments`).orderBy('n').get()).docs.map((d) => d.data());

  await t.test('lending policy: super admin only, validated, audited, defaults safe', async () => {
    const def = expect(await api('GET', '/api/admin/config/lending-policy', { token: sup.token }), 200);
    assert.deepEqual([def.lateFee.enabled, def.prepayment.enabled, def.prepayment.rebateBps], [false, true, 5000]);
    expect(await policy({ lateFee: { enabled: true }, reason: 'turn on late fees' }, A), 403, 'FORBIDDEN');
    for (const bad of [{}, { reason: 'long enough here' , lateFee: { graceDays: 99 } }, { reason: 'long enough here', prepayment: { rebateBps: 20000 } }, { reason: 'long enough here', lateFee: { nope: 1 } }, { lateFee: { enabled: true }, reason: 'x' }]) {
      assert.equal((await policy(bad)).status, 400, JSON.stringify(bad));
    }
    await setPolicy({ lateFee: { enabled: true, graceDays: 5, flatPaise: 25_000, capPaise: 50_000 } });
    assert.equal((await db().collection('audit_events').where('type', '==', 'lending_policy_set').get()).size >= 1, true);
  });

  await t.test('late fee: charged once per overdue instalment after the grace period, paid like any amount due', async () => {
    const { c, loanId } = await active();
    const longAgo = (d) => new Date(Date.now() - d * 864e5 + 5.5 * 3600e3).toISOString().slice(0, 10);
    const snap = await db().collection(`loan_schedules/${loanId}/installments`).where('n', '==', 1).get();
    await snap.docs[0].ref.update({ dueDate: longAgo(3) });
    await db().doc(`loans/${loanId}`).update({ 'summary.overdue': true, 'summary.nextDueDate': longAgo(3) });
    await jobs.applyLateFees();
    assert.equal((await instal(loanId))[0].lateFeePaise, undefined, 'inside the grace period: no fee');
    await snap.docs[0].ref.update({ dueDate: longAgo(10) });
    await db().doc(`loans/${loanId}`).update({ 'summary.nextDueDate': longAgo(10) });
    assert.ok((await jobs.applyLateFees()) >= 1);
    let i1 = (await instal(loanId))[0];
    assert.deepEqual([i1.lateFeePaise, i1.duePaise], [25_000, 216_667 + 25_000]);
    let d = await detail(loanId);
    assert.equal(d.loan.summary.outstandingPaise, 1_300_000 + 25_000);
    assert.equal(await jobs.applyLateFees(), 0, 'a second run charges nothing again');
    assert.equal((await instal(loanId))[0].lateFeePaise, 25_000);
    const note = (await db().collection(`users/${c.uid}/notifications`).where('type', '==', 'late_fee_applied').get()).docs[0]?.data();
    assert.ok(note && !/\d{3}/.test(note.body), 'the customer is told, without amounts in the push text');
    expect(await pay(loanId, 216_667 + 25_000), 201);
    d = await detail(loanId);
    assert.equal(d.schedule[0].status, 'paid');
    assert.equal(d.loan.summary.outstandingPaise, 1_300_000 - 216_667);
    await setPolicy({ lateFee: { enabled: false } });
    const { loanId: l2 } = await active();
    const s2 = await db().collection(`loan_schedules/${l2}/installments`).where('n', '==', 1).get();
    await s2.docs[0].ref.update({ dueDate: longAgo(20) });
    await db().doc(`loans/${l2}`).update({ 'summary.overdue': true, 'summary.nextDueDate': longAgo(20) });
    assert.equal(await jobs.applyLateFees(), 0, 'switched off: nothing is charged');
    await setPolicy({ lateFee: { enabled: true } });
  });

  await t.test('foreclosure: quote, online payment closes the loan, rebate applied, stale quotes are parked', async () => {
    const { c, loanId } = await active();
    const quote = (who = c) => api('GET', `/api/loans/${loanId}/foreclosure`, { token: who.token });
    expect(await quote(), 409, 'FORECLOSURE_TOO_EARLY'); // nothing repaid yet
    expect(await pay(loanId, 216_667), 201);
    const q = expect(await quote(), 200);
    // ₹3,000 interest over 6 instalments = ₹500 each; 5 untouched future instalments → ₹2,500 future interest; 50% rebate
    assert.deepEqual([q.outstandingPaise, q.rebatePaise, q.feePaise, q.payablePaise], [1_083_333, 125_000, 0, 958_333]);
    expect(await quote(await customer(uniq('other'))), 404, 'NOT_FOUND');
    const order = expect(await api('POST', `/api/loans/${loanId}/foreclosure/order`, { token: c.token, body: {} }), 201);
    assert.equal(order.amountPaise, 958_333);
    assert.equal(order.quote.payablePaise, 958_333);
    const { res } = capture(order, 958_333);
    assert.equal((await res).body.applied, true);
    const d = await detail(loanId);
    assert.equal(d.loan.status, 'CLOSED');
    assert.equal(d.loan.summary.outstandingPaise, 0);
    const payments = (await db().collection('loan_payments').where('loanId', '==', loanId).get()).docs.map((x) => x.data());
    assert.deepEqual(payments.map((p) => p.amountPaise).sort((a, b) => a - b), [216_667, 958_333]);
    const insts = await instal(loanId);
    assert.ok(insts.slice(1).every((i) => i.foreclosureRebatePaise === 25_000 && i.status === 'paid'));
    const docs = (await db().collection('documents').where('loanId', '==', loanId).get()).docs.map((x) => x.data().type);
    assert.ok(docs.includes('closure_certificate'), 'closure certificate queued');
    expect(await quote(), 409, 'LOAN_NOT_ACTIVE');

    // stale: the loan changes between the quote and the payment → the payment is held for a refund, the loan untouched
    const s = await active();
    expect(await pay(s.loanId, 216_667), 201);
    const o2 = expect(await api('POST', `/api/loans/${s.loanId}/foreclosure/order`, { token: s.c.token, body: {} }), 201);
    expect(await pay(s.loanId, 100_000), 201); // office records another payment meanwhile
    const late = capture(o2, o2.amountPaise);
    assert.equal((await late.res).body.parked, true);
    assert.equal((await detail(s.loanId)).loan.status, 'ACTIVE');
    assert.equal((await db().doc(`webhook_events/${(await db().collection('webhook_events').where('gatewayPaymentId', '==', late.p.id).get()).docs[0].id}`).get()).data().reason, 'QUOTE_STALE');
  });

  await t.test('foreclosure: fee policy, manual office foreclosure, switched off', async () => {
    await setPolicy({ prepayment: { feeBps: 200 } });
    const { loanId } = await active();
    expect(await pay(loanId, 216_667), 201);
    const q = expect(await api('GET', `/api/admin/loans/${loanId}/foreclosure`, { token: sup.token }), 200);
    // fee = 2% of (outstanding − future interest) = 2% of 833,333
    assert.deepEqual([q.rebatePaise, q.feePaise, q.payablePaise], [125_000, 16_666, 1_083_333 - 125_000 + 16_666]);
    expect(await api('POST', `/api/admin/loans/${loanId}/foreclose`, { token: sup.token, body: { channel: 'upi', reference: ref() } }), 403, 'FORBIDDEN');
    assert.equal((await api('POST', `/api/admin/loans/${loanId}/foreclose`, { token: A.token, body: { channel: 'cheque', reference: ref() } })).status, 400);
    const r = expect(await api('POST', `/api/admin/loans/${loanId}/foreclose`, { token: A.token, body: { channel: 'bank_transfer', reference: ref() } }), 201);
    assert.deepEqual([r.closed, r.payablePaise], [true, q.payablePaise]);
    assert.equal((await detail(loanId)).loan.status, 'CLOSED');
    await setPolicy({ prepayment: { feeBps: 0, enabled: false } });
    const off = await active();
    expect(await pay(off.loanId, 216_667), 201);
    expect(await api('GET', `/api/loans/${off.loanId}/foreclosure`, { token: off.c.token }), 409, 'FORECLOSURE_DISABLED');
    await setPolicy({ prepayment: { enabled: true } });
  });

  await t.test('waiver: a second admin must approve; amounts and states are guarded; reaching zero closes the loan', async () => {
    const { c, loanId } = await active();
    const request = (body, who = A, id = loanId) => api('POST', `/api/admin/loans/${id}/adjustments`, { token: who.token, body });
    const decide = (adjId, body, who = B) => api('POST', `/api/admin/adjustments/${adjId}/decide`, { token: who.token, body });
    for (const who of [uw, sup]) expect(await request({ kind: 'waiver', amountPaise: 1000, reason: 'hardship case approved' }, who), 403, 'FORBIDDEN');
    for (const bad of [{ kind: 'waiver', reason: 'hardship case approved' }, { kind: 'write_off', amountPaise: 5, reason: 'hardship case approved' }, { kind: 'waiver', amountPaise: 0, reason: 'hardship case approved' }, { kind: 'waiver', amountPaise: 100, reason: 'short' }, { kind: 'gift', amountPaise: 100, reason: 'hardship case approved' }]) {
      assert.equal((await request(bad)).status, 400, JSON.stringify(bad));
    }
    expect(await request({ kind: 'waiver', amountPaise: 9_999_999, reason: 'hardship case approved' }), 422, 'AMOUNT_EXCEEDS_OUTSTANDING');
    expect(await request({ kind: 'write_off', reason: 'customer untraceable' }), 409, 'WRITE_OFF_NEEDS_OVERDUE');
    const r = expect(await request({ kind: 'waiver', amountPaise: 100_000, reason: 'hardship case approved' }), 201);
    expect(await request({ kind: 'waiver', amountPaise: 1000, reason: 'second one while pending' }), 409, 'ADJUSTMENT_PENDING');
    expect(await decide(r.adjId, { approve: true, note: 'self approval' }, A), 403, 'FOUR_EYES');
    expect(await decide(r.adjId, { approve: true, note: 'ok' }, sup), 403, 'FORBIDDEN');
    assert.equal((await decide(r.adjId, { approve: 'yes', note: 'ok' })).status, 400);
    expect(await decide('adj_nope', { approve: true, note: 'ok' }), 404, 'NOT_FOUND');
    expect(await decide(r.adjId, { approve: true, note: 'approved after review' }), 200);
    expect(await decide(r.adjId, { approve: true, note: 'again' }), 409, 'ALREADY_DECIDED');
    let d = await detail(loanId);
    assert.equal(d.loan.summary.outstandingPaise, 1_300_000 - 100_000);
    assert.equal(d.schedule[0].duePaise, 216_667 - 100_000);
    const listed = expect(await api('GET', `/api/admin/adjustments?status=approved&loanId=${loanId}`, { token: sup.token }), 200).adjustments;
    assert.deepEqual([listed.length, listed[0].status, listed[0].decidedBy], [1, 'approved', B.adminId]);

    const r2 = expect(await request({ kind: 'waiver', amountPaise: 50_000, reason: 'not justified really' }), 201);
    expect(await decide(r2.adjId, { approve: false, note: 'rejected, not justified' }), 200);
    assert.equal((await detail(loanId)).loan.summary.outstandingPaise, 1_300_000 - 100_000, 'a rejected request changes nothing');

    // waive everything that is left: the loan closes, the customer is free to borrow again, a closure certificate is queued
    const rest = (await detail(loanId)).loan.summary.outstandingPaise;
    const r3 = expect(await request({ kind: 'waiver', amountPaise: rest, reason: 'settlement agreed in full' }), 201);
    const done = expect(await decide(r3.adjId, { approve: true, note: 'settlement approved' }), 200);
    assert.equal(done.closed, true);
    d = await detail(loanId);
    assert.deepEqual([d.loan.status, d.loan.summary.outstandingPaise], ['CLOSED', 0]);
    assert.equal((await db().doc(`lending_profiles/${c.uid}`).get()).data().activeLoanId, null);
    assert.ok((await db().collection('documents').where('loanId', '==', loanId).get()).docs.some((x) => x.data().type === 'closure_certificate'));
    assert.equal((await db().doc(`loans/${loanId}`).get()).data().closedAs, 'waived');
    L.assertNoLeak((await db().collection('audit_events').get()).docs.map((x) => x.data()));
  });

  await t.test('write-off: only an overdue loan; closes as written off, cannot be reversed back, customer stays locked', async () => {
    const { c, loanId } = await active();
    expect(await pay(loanId, 216_667), 201);
    const payment = (await db().collection('loan_payments').where('loanId', '==', loanId).get()).docs[0].data();
    await db().doc(`loans/${loanId}`).update({ 'summary.overdue': true });
    const r = expect(await api('POST', `/api/admin/loans/${loanId}/adjustments`, { token: A.token, body: { kind: 'write_off', reason: 'customer untraceable for months' } }), 201);
    expect(await api('POST', `/api/admin/adjustments/${r.adjId}/decide`, { token: B.token, body: { approve: true, note: 'written off as agreed' } }), 200);
    const loan = (await db().doc(`loans/${loanId}`).get()).data();
    assert.deepEqual([loan.status, loan.closedAs, loan.summary.outstandingPaise, loan.summary.writtenOffPaise], ['CLOSED', 'written_off', 0, 1_300_000 - 216_667]);
    assert.ok((await instal(loanId)).slice(1).every((i) => i.status === 'written_off'));
    expect(await api('POST', `/api/admin/payments/${payment.paymentId}/reverse`, { token: A.token, body: { reason: 'trying to reopen it' } }), 409, 'LOAN_WRITTEN_OFF');
    assert.equal((await db().doc(`lending_profiles/${c.uid}`).get()).data().activeLoanId, loanId, 'no new loans until staff reset the customer');
    assert.equal((await db().collection('documents').where('loanId', '==', loanId).where('type', '==', 'closure_certificate').get()).size, 0, 'no closure certificate for a write-off');
  });

  await t.test('refunds: parked payments go back to the customer once; ledger payments are protected', async () => {
    const { c, loanId } = await active();
    const o = expect(await api('POST', `/api/loans/${loanId}/payments/order`, { token: c.token, body: { amountPaise: 100_000 } }), 201);
    expect(await pay(loanId, 1_300_000), 201); // the loan is repaid another way, so the online payment cannot be applied
    const cap = capture(o, 100_000);
    assert.equal((await cap.res).body.parked, true);
    const reviews = expect(await api('GET', '/api/admin/payment-reviews', { token: A.token }), 200);
    assert.ok(reviews.parked.some((p) => p.gatewayPaymentId === cap.p.id && p.reason === 'LOAN_NOT_ACTIVE'));
    expect(await api('GET', '/api/admin/payment-reviews', { token: sup.token }), 403, 'FORBIDDEN');

    const refund = (body, who = A) => api('POST', '/api/admin/payment-reviews/refund', { token: who.token, body });
    expect(await refund({ gatewayPaymentId: cap.p.id, reason: 'duplicate of a bank payment' }, sup), 403, 'FORBIDDEN');
    assert.equal((await refund({ gatewayPaymentId: cap.p.id })).status, 400);
    expect(await refund({ gatewayPaymentId: 'pay_unknown_zzz', reason: 'does not exist' }), 404, 'PAYMENT_NOT_FOUND');
    expect(await refund({ gatewayPaymentId: cap.p.id, amountPaise: 200_000, reason: 'more than was paid' }), 422, 'AMOUNT_EXCEEDS_PAYMENT');
    const ok = expect(await refund({ gatewayPaymentId: cap.p.id, reason: 'duplicate of a bank payment' }), 200);
    assert.deepEqual([ok.status, ok.amountPaise], ['processed', 100_000]);
    assert.equal(gw.payments.get(cap.p.id).status, 'refunded');
    expect(await refund({ gatewayPaymentId: cap.p.id, reason: 'refund it once more' }), 409, 'PAYMENT_NOT_REFUNDABLE');
    const after = expect(await api('GET', '/api/admin/payment-reviews', { token: A.token }), 200);
    assert.ok(!after.parked.some((p) => p.gatewayPaymentId === cap.p.id), 'the review is closed');
    assert.equal((await db().collection('audit_events').where('type', '==', 'payment_refunded').get()).size >= 1, true);

    // an online payment that is on a loan's ledger cannot be refunded until it is reversed there
    const live = await active();
    const o2 = expect(await api('POST', `/api/loans/${live.loanId}/payments/order`, { token: live.c.token, body: { amountPaise: 100_000 } }), 201);
    const cap2 = capture(o2, 100_000);
    assert.equal((await cap2.res).body.applied, true);
    expect(await refund({ gatewayPaymentId: cap2.p.id, reason: 'customer asked for money back' }), 409, 'PAYMENT_IN_LEDGER');
    const ledger = (await db().collection('loan_payments').where('loanId', '==', live.loanId).get()).docs[0].data();
    expect(await api('POST', `/api/admin/payments/${ledger.paymentId}/reverse`, { token: A.token, body: { reason: 'customer asked for money back' } }), 200);
    expect(await refund({ gatewayPaymentId: cap2.p.id, reason: 'customer asked for money back' }), 200);

    // a review settled by hand
    const o3 = expect(await api('POST', `/api/loans/${live.loanId}/payments/order`, { token: live.c.token, body: { amountPaise: 50_000 } }), 201);
    const bad = capture(o3, 49_999);
    assert.equal((await bad.res).body.parked, true);
    const ev = (await db().collection('webhook_events').where('gatewayPaymentId', '==', bad.p.id).get()).docs[0];
    expect(await api('POST', `/api/admin/payment-reviews/${ev.id}/resolve`, { token: A.token, body: { note: 'sorted out with the customer' } }), 200);
    expect(await api('POST', `/api/admin/payment-reviews/${ev.id}/resolve`, { token: A.token, body: { note: 'sorted out with the customer' } }), 409, 'ALREADY_RESOLVED');
  });
});
