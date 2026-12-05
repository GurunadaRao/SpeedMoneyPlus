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
  const pick = (o, keys) => Object.fromEntries(keys.map((k) => [k, o[k]]));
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
    assert.deepEqual(Object.keys(col.online).sort(), ['amountPaise', 'closesAt', 'currency', 'gatewayQrId', 'mode', 'orderId', 'qrImageUrl']);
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
    assert.match(col.cash.receiptNo, /^RC[0-9A-Z]{13}$/);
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
    assert.ok(docs.filter((d) => d.type === 'emi_invoice').length >= 3, 'a receipt per payment, visible to the customer');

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

  await t.test('customer UPI: our own Pay sheet — QR order, same order on a repeat tap, the app polls until paid', async () => {
    const { c, loanId } = await active();
    const order = (body = {}, who = c) => api('POST', `/api/loans/${loanId}/payments/order`, { token: who.token, body });
    const status = (orderId, who = c, id = loanId) => api('GET', `/api/loans/${id}/payments/orders/${orderId}`, { token: who.token });
    const o = expect(await order({ amountPaise: 216_667 }), 201);
    assert.match(o.gatewayQrId, /^qr_/);
    assert.ok(o.qrImageUrl, 'a single-use QR for the exact amount');
    assert.equal(o.upi, null, 'no UPI app links without a live payee (test keys / fake gateway)');
    const left = new Date(o.closesAt).getTime() - Date.now();
    assert.ok(left > 110 * 60e3 && left <= 120 * 60e3, 'open for 2 hours');

    // a repeat tap, or a second phone, gets the same open order; another amount is another order
    assert.equal(expect(await order({ amountPaise: 216_667 }), 201).orderId, o.orderId);
    const other = expect(await order({ amountPaise: 1000 }), 201);
    assert.notEqual(other.orderId, o.orderId);

    // polling: nothing paid yet; only the owner, only under their loan
    assert.deepEqual(pick(expect(await status(o.orderId), 200), ['status', 'amountPaise', 'failureReason']), { status: 'created', amountPaise: 216_667, failureReason: null });
    expect(await status(o.orderId, await customer(uniq('m10s'))), 404, 'NOT_FOUND');
    expect(await status('ord_' + 'f'.repeat(24)), 404, 'NOT_FOUND');
    expect(await api('GET', `/api/loans/${loanId}/payments/orders/nope`, { token: c.token }), 404);
    expect(await api('GET', `/api/loans/${loanId}/payments/orders/${o.orderId}`, {}), 401);

    // a failed UPI try: the order stays open and the sheet shows why
    const bad = gw.capture({ qrId: o.gatewayQrId, amount: 216_667, status: 'failed' });
    bad.error_description = 'Incorrect UPI PIN';
    const f = expect(await status(o.orderId), 200);
    assert.deepEqual([f.status, f.failureReason], ['created', 'Incorrect UPI PIN']);

    // the customer pays on the QR (scan or UPI app link); no webhook: the poll asks the gateway and settles it
    const p = gw.capture({ qrId: o.gatewayQrId, amount: 216_667 });
    p.acquirer_data = { upi_transaction_id: '412345678901' };
    const paid = expect(await status(o.orderId), 200);
    assert.deepEqual([paid.status, paid.gatewayPaymentId, paid.utr, paid.failureReason], ['paid', p.id, '412345678901', null]);
    assert.match(paid.receiptNo, /^RC[0-9A-Z]{13}$/);
    assert.equal(paid.summary.outstandingPaise, 1_300_000 - 216_667);
    assert.deepEqual(expect(await status(o.orderId), 200), paid, 'polling again changes nothing');
    const late = await hook({ event: 'qr_code.credited', created_at: nowSec(), payload: { qr_code: { entity: { id: o.gatewayQrId } }, payment: { entity: { id: p.id, order_id: null, amount: 216_667, status: 'captured' } } } });
    assert.equal(late.body.duplicate, true, 'the late webhook is a duplicate');
    assert.equal((await paymentsOf(loanId)).length, 1, 'counted once');
    expect(await api('POST', `/api/loans/${loanId}/payments/orders/${o.orderId}/cancel`, { token: c.token }), 409, 'ALREADY_PAID');
    assert.notEqual(expect(await order({ amountPaise: 216_667 }), 201).orderId, o.orderId, 'a paid order is never handed out again');
  });

  await t.test('customer UPI: cancel closes the QR; a payment made just before still counts; expiry; QR not available', async () => {
    const { c, loanId } = await active();
    const order = (body = {}) => api('POST', `/api/loans/${loanId}/payments/order`, { token: c.token, body });
    const cancel = (orderId, who = c) => api('POST', `/api/loans/${loanId}/payments/orders/${orderId}/cancel`, { token: who.token });
    const o = expect(await order({ amountPaise: 30_000 }), 201);
    expect(await cancel(o.orderId, await customer(uniq('m10x'))), 404, 'NOT_FOUND');
    assert.equal(expect(await cancel(o.orderId), 200).status, 'cancelled');
    assert.ok(gw.closedQrs.has(o.gatewayQrId), 'closed at the gateway');
    assert.equal(expect(await cancel(o.orderId), 200).status, 'cancelled', 'cancelling twice is harmless');
    assert.notEqual(expect(await order({ amountPaise: 30_000 }), 201).orderId, o.orderId, 'a cancelled order is not reused');
    // money that reached the QR a moment before it closed is still applied, never dropped
    const p = gw.capture({ qrId: o.gatewayQrId, amount: 30_000 });
    const wh = await hook({ event: 'qr_code.credited', created_at: nowSec(), payload: { qr_code: { entity: { id: o.gatewayQrId } }, payment: { entity: { id: p.id, order_id: null, amount: 30_000, status: 'captured' } } } });
    assert.equal(wh.body.applied, true);
    assert.equal(await outstanding(loanId), 1_300_000 - 30_000);

    // a QR past its time: shown as expired, and the next tap gets a fresh one
    const e = expect(await order({ amountPaise: 40_000 }), 201);
    await db().doc(`payment_orders/${e.orderId}`).update({ closesAt: new Date(Date.now() - 1000) });
    assert.equal(expect(await api('GET', `/api/loans/${loanId}/payments/orders/${e.orderId}`, { token: c.token }), 200).status, 'expired');
    assert.notEqual(expect(await order({ amountPaise: 40_000 }), 201).orderId, e.orderId);

    // the gateway account cannot make QR codes: the order still opens for the gateway checkout, without a QR,
    // and a repeat tap gets that same order back
    gw.qrUnavailable = true;
    try {
      const noQr = expect(await order({ amountPaise: 50_000 }), 201);
      assert.deepEqual([noQr.gatewayQrId, noQr.qrImageUrl, noQr.upi], [null, null, null]);
      assert.match(noQr.gatewayOrderId, /^order_/, 'payable through the checkout');
      assert.equal(noQr.keyId, gw.publicKey);
      assert.equal(expect(await order({ amountPaise: 50_000 }), 201).orderId, noQr.orderId, 'reused, not a second order');
      // the server now runs with another gateway account (fake → test keys → live): that order can't be paid there
      const key = gw.publicKey;
      gw.publicKey = 'rzp_test_another_account';
      try {
        const fresh = expect(await order({ amountPaise: 50_000 }), 201);
        assert.notEqual(fresh.orderId, noQr.orderId, 'an order from another gateway key is not reused');
        assert.equal(fresh.keyId, 'rzp_test_another_account');
      } finally { gw.publicKey = key; }
    } finally { gw.qrUnavailable = false; }
  });

  await t.test('gateway account without QR codes: an agent checkout collection still opens; an agent QR is refused', async () => {
    const { loanId } = await active();
    const ag = await agent(uniq('agq'));
    expect(await api('POST', `/api/admin/loans/${loanId}/assign-agent`, { token: A.token, body: { agentId: ag.uid } }), 200);
    gw.qrUnavailable = true;
    try {
      const col = expect(await api('POST', '/api/agent/collections', { token: ag.token, headers: idem(), body: { loanId, onlinePaise: 30_000, onlineMode: 'checkout' } }), 201);
      assert.equal(col.status, 'awaiting_online');
      assert.deepEqual([col.online.mode, typeof col.online.gatewayOrderId], ['checkout', 'string']);
      expect(await api('POST', '/api/agent/collections', { token: ag.token, headers: idem(), body: { loanId, onlinePaise: 30_000, onlineMode: 'upi_qr' } }), 502, 'PAYMENT_PROVIDER_ERROR');
    } finally { gw.qrUnavailable = false; }
  });

  await t.test('cancelling an unpaid online collection puts its carry-forward back', async () => {
    const { loanId } = await active();
    const ag = await agent(uniq('agc'));
    expect(await api('POST', `/api/admin/loans/${loanId}/assign-agent`, { token: A.token, body: { agentId: ag.uid } }), 200);
    const dues = async () => expect(await api('GET', `/api/admin/loans/${loanId}`, { token: A.token }), 200).schedule.map((i) => [i.duePaise, i.status]);
    const before = await dues();
    // ₹1,000 online on a ₹2,166.67 instalment, the rest (₹1,166.67) carried to the next one; the customer never pays
    const col = expect(await api('POST', '/api/agent/collections', { token: ag.token, headers: idem(), body: { loanId, onlinePaise: 100_000, carryForward: true, onlineMode: 'checkout' } }), 201);
    assert.deepEqual(col.carriedForward, { fromN: 1, toN: 2, amountPaise: 116_667 });
    assert.deepEqual((await dues()).slice(0, 2).map(([d]) => d), [100_000, 216_667 + 116_667]);
    expect(await api('POST', `/api/agent/collections/${col.collectionId}/cancel`, { token: ag.token }), 200);
    assert.deepEqual(await dues(), before, 'every instalment back to what it was');
    assert.equal(await outstanding(loanId), 1_300_000, 'nothing was paid');
    assert.equal((await db().doc(`agent_collections/${col.collectionId}`).get()).data().carryReversed, true);
  });

  await t.test('agent UPI QR: cancel withdraws the online part (cash stays); an open QR comes back after a restart', async () => {
    const { loanId } = await active();
    const ag = await agent(uniq('agx'));
    const other = await agent(uniq('agx'));
    expect(await api('POST', `/api/admin/loans/${loanId}/assign-agent`, { token: A.token, body: { agentId: ag.uid } }), 200);
    const col = expect(await api('POST', '/api/agent/collections', { token: ag.token, headers: idem(), body: { loanId, cashPaise: 20_000, onlinePaise: 30_000, onlineMode: 'upi_qr' } }), 201);
    const detail = async () => expect(await api('GET', `/api/agent/loans/${loanId}`, { token: ag.token }), 200);
    const reopened = (await detail()).openCollection;
    assert.deepEqual([reopened.collectionId, reopened.online.qrImageUrl], [col.collectionId, col.online.qrImageUrl], 'the same QR, not a new one');
    const cancel = (who = ag, id = col.collectionId) => api('POST', `/api/agent/collections/${id}/cancel`, { token: who.token });
    expect(await cancel(other), 404, 'NOT_FOUND');
    expect(await cancel(ag, 'col_nope'), 404, 'NOT_FOUND');
    const done = expect(await cancel(), 200);
    assert.equal(done.status, 'cancelled');
    assert.ok(gw.closedQrs.has(col.online.gatewayQrId));
    assert.equal((await detail()).openCollection, null);
    assert.equal(await outstanding(loanId), 1_300_000 - 20_000, 'the cash part stays recorded; the online part stays owed');
    assert.equal(expect(await cancel(), 200).status, 'cancelled', 'again: harmless');

    // a paid QR cannot be cancelled (the customer paid just before the agent tapped cancel)
    const col2 = expect(await api('POST', '/api/agent/collections', { token: ag.token, headers: idem(), body: { loanId, onlinePaise: 10_000, onlineMode: 'upi_qr' } }), 201);
    gw.capture({ qrId: col2.online.gatewayQrId, amount: 10_000 });
    expect(await cancel(ag, col2.collectionId), 409, 'ALREADY_PAID');
    assert.equal(expect(await api('GET', `/api/agent/collections/${col2.collectionId}`, { token: ag.token }), 200).status, 'completed');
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
