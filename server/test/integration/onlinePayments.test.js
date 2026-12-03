// Phase 3 M10: Razorpay hardening — checkout verify fallback, webhook replay window, agent UPI QR, daily reconciliation.
// The fake gateway plays Razorpay's side (capture / fetch). Run via: npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq, idem } = require('../helpers/emu');
const L = require('../helpers/loans');
const { sign, getGateway } = require('../../src/loans/gateway');
const { AppError } = require('../../src/errors');

test('online payments (M10)', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, agent, db, config } = h;
  Object.assign(config, { devOtpBypass: true });
  Object.assign(config.policy, { otpResendCooldownSec: 0, otpMaxPerHour: 100000 });
  const gw = getGateway();
  const A = await admin('admin', `m10-a-${uniq('x')}@loan-test.in`);
  const B = await admin('admin', `m10-b-${uniq('x')}@loan-test.in`);
  const C = await admin('admin', `m10-c-${uniq('x')}@loan-test.in`);
  const uw = await admin('underwriter');
  const product = await L.newProduct(h, A);

  async function active() {
    const c = await customer(uniq('m10'));
    const loanId = await L.signedLoan(h, C, c, product.productId, C);
    expect(await api('POST', `/api/admin/loans/${loanId}/disbursement/start`, { token: A.token, body: {} }), 200);
    expect(await api('POST', `/api/admin/loans/${loanId}/disbursement/confirm`, { token: B.token, body: { utr: `U${Date.now()}${Math.random().toString(36).slice(2, 8)}`.toUpperCase(), amountPaise: 945_000 } }), 200);
    return { c, loanId };
  }
  const hook = (payload, eventId = uniq('evt_')) => {
    const body = JSON.stringify(payload);
    return fetch(`${h.base}/api/payments/webhook`, {
      method: 'POST', headers: { 'Content-Type': 'application/json', 'x-razorpay-event-id': eventId, 'x-razorpay-signature': sign(config.payments.webhookSecret, Buffer.from(body)) }, body,
    }).then(async (r) => ({ status: r.status, body: await r.json() }));
  };
  const nowSec = () => Math.floor(Date.now() / 1000);
  const capturedEvt = (p, createdAt = nowSec()) => ({ event: 'payment.captured', ...(createdAt === null ? {} : { created_at: createdAt }), payload: { payment: { entity: p } } });
  const paymentsOf = async (loanId) => (await db().collection('loan_payments').where('loanId', '==', loanId).get()).docs.map((d) => d.data());
  const outstanding = async (loanId) => expect(await api('GET', `/api/admin/loans/${loanId}`, { token: uw.token }), 200).loan.summary.outstandingPaise;

  await t.test('checkout verify: the app confirms a payment at once; the late webhook is then a duplicate', async () => {
    const { c, loanId } = await active();
    const o = expect(await api('POST', `/api/loans/${loanId}/payments/order`, { token: c.token, body: { amountPaise: 216_667 } }), 201);
    const verify = (body, who = c) => api('POST', `/api/loans/${loanId}/payments/verify`, { token: who.token, body });
    const p = gw.capture({ orderId: o.gatewayOrderId, amount: 216_667 });
    const good = { orderId: o.orderId, razorpayPaymentId: p.id, razorpaySignature: sign(gw.keySecret, `${o.gatewayOrderId}|${p.id}`) };

    expect(await verify({ ...good, razorpaySignature: 'a'.repeat(64) }), 400, 'INVALID_SIGNATURE');
    expect(await verify({ ...good, razorpaySignature: sign('not-the-key-secret', `${o.gatewayOrderId}|${p.id}`) }), 400, 'INVALID_SIGNATURE');
    for (const bad of [{}, { ...good, orderId: 'ord_x' }, { ...good, extra: 1 }, { ...good, razorpaySignature: 'zz' }]) assert.equal((await verify(bad)).status, 400, JSON.stringify(bad));
    expect(await verify(good, await customer(uniq('m10o'))), 404, 'NOT_FOUND'); // someone else's order
    assert.equal(await outstanding(loanId), 1_300_000, 'nothing applied yet');

    const r = expect(await verify(good), 200);
    assert.equal(r.status, 'paid');
    assert.equal(r.summary.outstandingPaise, 1_300_000 - 216_667);
    assert.deepEqual(expect(await verify(good), 200), r, 'verifying again is harmless');
    const wh = await hook(capturedEvt({ id: p.id, order_id: o.gatewayOrderId, amount: 216_667, status: 'captured' }));
    assert.deepEqual([wh.status, wh.body.duplicate], [200, true]);
    assert.equal((await paymentsOf(loanId)).length, 1, 'counted once across verify + webhook');

    // a signed pair whose payment the gateway has not captured yet: "processing", nothing applied
    const o2 = expect(await api('POST', `/api/loans/${loanId}/payments/order`, { token: c.token, body: { amountPaise: 1000 } }), 201);
    const p2 = gw.capture({ orderId: o2.gatewayOrderId, amount: 1000, status: 'authorized' });
    const r2 = expect(await verify({ orderId: o2.orderId, razorpayPaymentId: p2.id, razorpaySignature: sign(gw.keySecret, `${o2.gatewayOrderId}|${p2.id}`) }), 200);
    assert.equal(r2.status, 'processing');
    // a valid signature for a payment the gateway does not know: refused
    expect(await verify({ orderId: o2.orderId, razorpayPaymentId: 'pay_unknown_123', razorpaySignature: sign(gw.keySecret, `${o2.gatewayOrderId}|pay_unknown_123`) }), 422, 'PAYMENT_NOT_FOUND');
    assert.equal((await paymentsOf(loanId)).length, 1);
  });

  await t.test('webhook: replay window and QR captures without an order', async () => {
    const { c, loanId } = await active();
    const o = expect(await api('POST', `/api/loans/${loanId}/payments/order`, { token: c.token, body: { amountPaise: 50_000 } }), 201);
    const entity = () => ({ id: uniq('pay_').padEnd(20, 'r'), order_id: o.gatewayOrderId, amount: 50_000, status: 'captured' });
    for (const [label, createdAt, reason] of [['stale', nowSec() - 4 * 86400, 'STALE_EVENT'], ['future', nowSec() + 3600, 'STALE_EVENT'], ['undated', null, 'STALE_EVENT']]) {
      const eventId = uniq('evt_old_');
      const r = await hook(capturedEvt(entity(), createdAt), eventId);
      assert.deepEqual([r.status, r.body.parked], [200, true], label);
      assert.equal((await db().doc(`webhook_events/${eventId}`).get()).data().reason, reason);
    }
    assert.equal((await paymentsOf(loanId)).length, 0, 'replayed events never move money');
    const qrCapture = await hook(capturedEvt({ id: uniq('pay_').padEnd(20, 'q'), order_id: null, amount: 50_000, status: 'captured' }));
    assert.deepEqual(qrCapture.body, { ok: true, ignored: true }, 'a capture without an order (QR) comes as qr_code.credited');
    assert.equal((await db().doc(`payment_orders/${o.orderId}`).get()).data().status, 'created', 'still payable');
  });

  await t.test('agent UPI QR: single-use QR for the exact amount; paid → collection completed; the app polls it', async () => {
    const { loanId } = await active();
    const ag = await agent(uniq('agq'));
    const other = await agent(uniq('agq'));
    expect(await api('POST', `/api/admin/loans/${loanId}/assign-agent`, { token: A.token, body: { agentId: ag.uid } }), 200);
    const col = expect(await api('POST', '/api/agent/collections', { token: ag.token, headers: idem(), body: { loanId, cashPaise: 50_000, onlinePaise: 80_000, onlineMode: 'upi_qr' } }), 201);
    assert.equal(col.status, 'awaiting_online');
    assert.deepEqual(Object.keys(col.online).sort(), ['amountPaise', 'currency', 'gatewayQrId', 'mode', 'orderId', 'qrImageUrl']);
    assert.equal(col.online.mode, 'upi_qr');
    expect(await api('POST', '/api/agent/collections', { token: ag.token, headers: idem(), body: { loanId, onlinePaise: 1000, onlineMode: 'card' } }), 400, 'VALIDATION_ERROR');

    const poll = (who = ag, id = col.collectionId) => api('GET', `/api/agent/collections/${id}`, { token: who.token });
    assert.equal(expect(await poll(), 200).status, 'awaiting_online');
    expect(await poll(other), 404, 'NOT_FOUND');
    expect(await poll(ag, 'col_nope'), 404, 'NOT_FOUND');

    const p = gw.capture({ qrId: col.online.gatewayQrId, amount: 80_000 });
    const qrEvt = (qrId, amount = 80_000, id = p.id) => ({ event: 'qr_code.credited', created_at: nowSec(), payload: { qr_code: { entity: { id: qrId } }, payment: { entity: { id, order_id: null, amount, status: 'captured' } } } });
    expect(await hook({ event: 'qr_code.credited', created_at: nowSec(), payload: { payment: { entity: { id: p.id, amount: 80_000, status: 'captured' } } } }), 400, 'INVALID_PAYLOAD');
    const unknown = await hook(qrEvt('qr_does_not_exist', 80_000, uniq('pay_').padEnd(20, 'u')));
    assert.equal(unknown.body.parked, true);
    const r = await hook(qrEvt(col.online.gatewayQrId));
    assert.deepEqual([r.status, r.body.applied], [200, true]);
    const done = expect(await poll(), 200);
    assert.equal(done.status, 'completed');
    const online = (await paymentsOf(loanId)).find((x) => x.channel === 'online');
    assert.deepEqual([online.amountPaise, online.agentId, online.reference], [80_000, ag.uid, p.id], 'credited to the agent who showed the QR');
    assert.equal((await hook(qrEvt(col.online.gatewayQrId))).body.duplicate, true, 'redelivery: not counted again');
    assert.equal((await paymentsOf(loanId)).length, 2, 'one cash + one QR payment');
  });

  await t.test('agent checkout: online + cash in one visit; "Check payment" asks the gateway (no webhook); partial carry; every case', async () => {
    const { c, loanId } = await active();
    const ag = await agent(uniq('agc'));
    const other = await agent(uniq('agc'));
    expect(await api('POST', `/api/admin/loans/${loanId}/assign-agent`, { token: A.token, body: { agentId: ag.uid } }), 200);
    const post = (body, key = idem(), who = ag) => api('POST', '/api/agent/collections', { token: who.token, headers: key, body });
    const poll = (id, who = ag) => api('GET', `/api/agent/collections/${id}`, { token: who.token });

    // both: cash recorded now (with a receipt), the online part is a checkout order for exactly that amount
    const col = expect(await post({ loanId, cashPaise: 100_000, onlinePaise: 116_667, onlineMode: 'checkout' }), 201);
    assert.equal(col.status, 'awaiting_online');
    assert.deepEqual(Object.keys(col.online).sort(), ['amountPaise', 'currency', 'gatewayOrderId', 'keyId', 'mode', 'orderId']);
    assert.deepEqual([col.online.mode, col.online.amountPaise, col.online.currency], ['checkout', 116_667, 'INR']);
    assert.match(col.cash.receiptNo, /^RCPT-/);
    assert.equal(await outstanding(loanId), 1_300_000 - 100_000, 'cash counted at once; online not yet');

    // not paid yet: checking changes nothing, however many times
    for (let i = 0; i < 2; i++) assert.equal(expect(await poll(col.collectionId), 200).status, 'awaiting_online');
    assert.equal(await outstanding(loanId), 1_200_000);
    expect(await poll(col.collectionId, other), 404, 'NOT_FOUND');

    // authorised but not captured → still waiting
    gw.capture({ orderId: col.online.gatewayOrderId, amount: 116_667, status: 'authorized' });
    assert.equal(expect(await poll(col.collectionId), 200).status, 'awaiting_online');

    // captured at the gateway, webhook never arrives: "Check payment" settles it, exactly once
    const paid = gw.capture({ orderId: col.online.gatewayOrderId, amount: 116_667 });
    const done = expect(await poll(col.collectionId), 200);
    assert.deepEqual([done.status, done.outstandingPaise !== undefined], ['completed', true]);
    assert.equal(await outstanding(loanId), 1_300_000 - 216_667, 'cash + online both applied');
    assert.equal(expect(await poll(col.collectionId), 200).status, 'completed');
    assert.equal((await paymentsOf(loanId)).filter((x) => x.channel === 'online').length, 1, 'polling twice never double-counts');
    const late = await hook(capturedEvt({ id: paid.id, order_id: col.online.gatewayOrderId, amount: 116_667, status: 'captured' }));
    assert.equal(late.body.duplicate, true, 'a late webhook for the same payment is a duplicate');
    assert.equal((await paymentsOf(loanId)).length, 2);

    // online only, partial: the unpaid rest of the instalment moves to the next one, and the receipt is the customer's too
    const part = expect(await post({ loanId, onlinePaise: 50_000, carryForward: true, onlineMode: 'checkout' }), 201);
    gw.capture({ orderId: part.online.gatewayOrderId, amount: 50_000 });
    assert.equal(expect(await poll(part.collectionId), 200).status, 'completed');
    const insts = expect(await api('GET', `/api/loans/${loanId}/schedule`, { token: c.token }), 200).installments;
    assert.equal(insts[0].status, 'paid', 'instalment 1 was paid in full by the first visit (cash + online)');
    assert.equal(insts[1].status, 'paid', 'the partial ₹500 settled instalment 2: its unpaid rest was carried out');
    assert.equal(insts[1].paidPaise, 50_000);
    assert.equal(insts[2].duePaise, 216_667 + (216_667 - 50_000), 'and landed on instalment 3');
    const docs = expect(await api('GET', `/api/documents?loanId=${loanId}`, { token: c.token }), 200).documents;
    assert.ok(docs.filter((d) => d.type === 'receipt').length >= 3, 'a receipt per payment, visible to the customer');

    // refusals: more than owed, nothing to collect, a checkout the customer never paid stays open
    expect(await post({ loanId, onlinePaise: 99_999_999, onlineMode: 'checkout' }), 422, 'OVERPAYMENT');
    expect(await post({ loanId, onlineMode: 'checkout' }), 400, 'VALIDATION_ERROR');
    const open = expect(await post({ loanId, onlinePaise: 20_000, onlineMode: 'checkout' }), 201);
    assert.equal(expect(await poll(open.collectionId), 200).status, 'awaiting_online');
  });

  await t.test('gateway outage while checking: the agent still sees the last known state, not an error', async () => {
    const { loanId } = await active();
    const ag = await agent(uniq('agu'));
    expect(await api('POST', `/api/admin/loans/${loanId}/assign-agent`, { token: A.token, body: { agentId: ag.uid } }), 200);
    const col = expect(await api('POST', '/api/agent/collections', { token: ag.token, headers: idem(), body: { loanId, onlinePaise: 30_000, onlineMode: 'checkout' } }), 201);
    const real = gw.fetchOrderPayments;
    gw.fetchOrderPayments = async () => { throw new AppError(502, 'PAYMENT_PROVIDER_UNAVAILABLE'); };
    try {
      const r = expect(await api('GET', `/api/agent/collections/${col.collectionId}`, { token: ag.token }), 200);
      assert.equal(r.status, 'awaiting_online');
    } finally { gw.fetchOrderPayments = real; }
  });

  await t.test('reconciliation: applies a payment whose webhook never came; flags gateway mismatches once', async () => {
    const { c, loanId } = await active();
    const o = expect(await api('POST', `/api/loans/${loanId}/payments/order`, { token: c.token, body: { amountPaise: 70_000 } }), 201);
    const p = gw.capture({ orderId: o.gatewayOrderId, amount: 70_000 });
    const jobs = require('../../src/jobs');
    await jobs.reconcilePayments();
    assert.equal((await paymentsOf(loanId)).length, 0, 'a fresh order is left to its webhook');
    await db().doc(`payment_orders/${o.orderId}`).update({ createdAt: new Date(Date.now() - 30 * 60e3) }); // 30 minutes ago
    assert.ok((await jobs.reconcilePayments()) >= 1);
    const [pay] = await paymentsOf(loanId);
    assert.deepEqual([pay.amountPaise, pay.reference, pay.channel], [70_000, p.id, 'online']);
    assert.equal((await db().doc(`payment_orders/${o.orderId}`).get()).data().status, 'paid');
    await jobs.reconcilePayments();
    assert.equal((await paymentsOf(loanId)).length, 1, 'running again changes nothing');
    assert.equal((await db().doc(`payment_mismatches/${pay.paymentId}`).get()).exists, false, 'matches the gateway');

    // the money is refunded at the gateway (outside our books): staff hear about it, once
    gw.payments.get(p.id).status = 'refunded';
    await jobs.reconcilePayments();
    await jobs.reconcilePayments();
    const mm = (await db().doc(`payment_mismatches/${pay.paymentId}`).get()).data();
    assert.deepEqual([mm.reason, mm.loanId, mm.status], ['gateway_refunded', loanId, 'open']);
    const alerts = (await db().collection('audit_events').where('type', '==', 'payment_mismatch').get()).docs.filter((d) => d.data().meta.paymentId === pay.paymentId);
    assert.equal(alerts.length, 1, 'alerted once');
    assert.ok((await db().collection('admin_inbox').where('type', '==', 'payment_mismatch').get()).size >= 1);
    L.assertNoLeak((await db().collection('audit_events').get()).docs.map((x) => x.data()));
  });
});
