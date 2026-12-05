// Phase 9: repayment ledger, closure, reversal, agent cash + handover, online orders + signed webhook. Run via: npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq, idem } = require('../helpers/emu');
const L = require('../helpers/loans');
const { sign } = require('../../src/loans/gateway');

const ref = () => uniq('REF').toUpperCase().padEnd(12, 'X');

test('loan payments', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, agent, db, config } = h;
  Object.assign(config, { devOtpBypass: true });
  Object.assign(config.policy, { otpResendCooldownSec: 0, otpMaxPerHour: 100000 });
  const A = await admin('admin', `pay-a-${uniq('x')}@loan-test.in`); // starts payouts, records payments
  const B = await admin('admin', `pay-b-${uniq('x')}@loan-test.in`); // confirms payouts
  const C = await admin('admin', `pay-c-${uniq('x')}@loan-test.in`); // verifies bank details
  const uw = await admin('underwriter');
  const sup = await admin('support');
  const product = await L.newProduct(h, A);

  // An ACTIVE loan: ₹10,000 / 6 months monthly, total ₹13,000 = 4 × 216,667 + 2 × 216,666 paise.
  async function active(over) {
    const c = await customer(uniq('pc'));
    const loanId = await L.signedLoan(h, C, c, product.productId, C, over);
    expect(await api('POST', `/api/admin/loans/${loanId}/disbursement/start`, { token: A.token, body: {} }), 200);
    expect(await api('POST', `/api/admin/loans/${loanId}/disbursement/confirm`, { token: B.token, body: { utr: `U${Date.now()}${Math.random().toString(36).slice(2, 8)}`.toUpperCase(), amountPaise: 945_000 } }), 200);
    return { c, loanId };
  }
  const pay = (loanId, amountPaise, over = {}, who = A) => api('POST', `/api/admin/loans/${loanId}/payments`, { token: who.token, body: { amountPaise, channel: 'bank_transfer', reference: ref(), ...over } });
  const detail = async (loanId) => expect(await api('GET', `/api/admin/loans/${loanId}`, { token: uw.token }), 200);
  const paid = (d) => d.schedule.map((i) => i.paidPaise);
  const assertConsistent = (d) => {
    assert.equal(d.schedule.reduce((s, i) => s + i.paidPaise, 0), d.loan.summary.paidPaise, 'instalments and summary agree');
    assert.equal(d.schedule.reduce((s, i) => s + i.duePaise - i.paidPaise, 0), d.loan.summary.outstandingPaise);
    for (const i of d.schedule) assert.ok(i.paidPaise >= 0 && i.paidPaise <= i.duePaise);
  };

  await t.test('record: permission and validation', async () => {
    const { c, loanId } = await active();
    for (const who of [uw, sup]) expect(await pay(loanId, 100_000, {}, who), 403, 'FORBIDDEN');
    expect(await api('POST', `/api/admin/loans/${loanId}/payments`, { token: c.token, body: { amountPaise: 1000, channel: 'upi', reference: ref() } }), 403, 'FORBIDDEN');
    expect(await api('POST', `/api/admin/loans/${loanId}/payments`, { body: {} }), 401);
    for (const bad of [{ amountPaise: 0 }, { amountPaise: -5 }, { amountPaise: 1000.5 }, { amountPaise: '1000' }, { channel: 'cheque' }, { reference: 'short' }, { reference: 'has space in it' }, { extra: 1 }]) {
      assert.equal((await pay(loanId, 100_000, bad)).status, 400, JSON.stringify(bad));
    }
    const noRef = await api('POST', `/api/admin/loans/${loanId}/payments`, { token: A.token, body: { amountPaise: 1000, channel: 'upi' } });
    assert.equal(noRef.status, 400);
    expect(await pay(`ln_${'0'.repeat(24)}`, 1000), 404, 'NOT_FOUND');
    const idle = await customer(uniq('pi')); const approvedOnly = await L.approvedLoan(h, A, idle, product.productId);
    expect(await pay(approvedOnly, 1000), 409, 'LOAN_NOT_ACTIVE');
    assert.deepEqual(paid(await detail(loanId)), [0, 0, 0, 0, 0, 0], 'nothing was recorded');
  });

  await t.test('allocation: oldest first, partial payments carry over, overpayment refused, references unique', async () => {
    const { c, loanId } = await active();
    const r1 = expect(await pay(loanId, 216_667), 201);
    assert.match(r1.receiptNo, /^RC[0-9A-HJKMNP-TV-Z]{13}$/, 'receipt number: 15 characters');
    assert.equal(r1.summary.outstandingPaise, 1_083_333);
    let d = await detail(loanId);
    assert.deepEqual(paid(d), [216_667, 0, 0, 0, 0, 0]);
    assert.deepEqual(d.schedule.map((i) => i.status), ['paid', 'due', 'due', 'due', 'due', 'due']);
    assert.equal(d.loan.summary.nextDueDate, d.schedule[1].dueDate);

    expect(await pay(loanId, 100_000), 201); // partial on instalment 2
    d = await detail(loanId);
    assert.deepEqual(d.schedule.map((i) => [i.paidPaise, i.status]).slice(0, 3), [[216_667, 'paid'], [100_000, 'partial'], [0, 'due']]);
    expect(await pay(loanId, 300_000), 201); // finishes 2 (116,667), then 3 (183,333)
    d = await detail(loanId);
    assert.deepEqual(paid(d), [216_667, 216_667, 183_333, 0, 0, 0]);
    assert.deepEqual(d.schedule.slice(0, 3).map((i) => i.status), ['paid', 'paid', 'partial']);
    assertConsistent(d);
    assert.equal(d.loan.summary.paidPaise, 616_667);

    const sameRef = ref();
    expect(await pay(loanId, 10_000, { reference: sameRef }), 201);
    const before = await detail(loanId);
    expect(await pay(loanId, 10_000, { reference: sameRef }), 409, 'DUPLICATE_PAYMENT');
    expect(await pay(loanId, 10_000, { reference: sameRef, channel: 'upi' }), 201); // the same text on another channel is a different reference
    expect(await pay(loanId, before.loan.summary.outstandingPaise - 10_000 + 1, {}), 422, 'OVERPAYMENT');
    assert.equal((await detail(loanId)).loan.summary.outstandingPaise, before.loan.summary.outstandingPaise - 10_000, 'refused payments change nothing');
    assert.equal((await db().collection('loan_payments').where('loanId', '==', loanId).get()).size, 5);

    const view = expect(await api('GET', `/api/loans/${loanId}/payments`, { token: c.token }), 200);
    assert.equal(view.payments.length, 5);
    for (const p of view.payments) assert.deepEqual(Object.keys(p).sort(), ['allocations', 'amountPaise', 'channel', 'createdAt', 'paymentId', 'receiptNo', 'status'], 'no references or staff ids for the customer');
    const adminView = expect(await api('GET', `/api/admin/loans/${loanId}/payments`, { token: sup.token }), 200).payments;
    assert.ok(adminView.every((p) => p.reference && p.recordedBy.role === 'admin'));
  });

  await t.test('closure: the last paisa closes the loan, frees the customer, starts retention', async () => {
    const { c, loanId } = await active();
    expect(await pay(loanId, 1_300_000 - 1), 201);
    assert.equal((await detail(loanId)).loan.status, 'ACTIVE');
    const last = expect(await pay(loanId, 1), 201);
    assert.equal(last.closed, true);
    const d = await detail(loanId);
    assert.equal(d.loan.status, 'CLOSED');
    assert.deepEqual([d.loan.summary.outstandingPaise, d.loan.summary.nextDueDate, d.loan.summary.overdue], [0, null, false]);
    assert.ok(d.schedule.every((i) => i.status === 'paid'));
    assertConsistent(d);
    const stored = (await db().doc(`loans/${loanId}`).get()).data();
    assert.ok(stored.closedAt && stored.piiPurgeAt === null && stored.piiPurged === false);
    assert.equal((await db().doc(`lending_profiles/${c.uid}`).get()).data().activeLoanId, null);
    assert.equal((await db().collection(`users/${c.uid}/notifications`).where('type', '==', 'loan_closed').get()).size, 1);
    expect(await pay(loanId, 1), 409, 'LOAN_NOT_ACTIVE');
    expect(await api('POST', `/api/loans/${loanId}/payments/order`, { token: c.token, body: {} }), 409, 'LOAN_NOT_ACTIVE');
    expect(await api('POST', '/api/loans', { token: c.token, headers: idem(), body: L.applyBody(product.productId) }), 201); // free to borrow again
  });

  await t.test('concurrency: parallel payments never lose an update or over-allocate', async () => {
    const { loanId } = await active();
    const rs = await Promise.all(Array.from({ length: 8 }, () => pay(loanId, 100_000)));
    assert.deepEqual(rs.map((r) => r.status), Array(8).fill(201), rs.map((r) => r.text).join(' | '));
    let d = await detail(loanId);
    assert.equal(d.loan.summary.paidPaise, 800_000);
    assertConsistent(d);

    // 500,000 left: five parallel payments of 100,000 fit exactly; the sixth would overpay
    const six = await Promise.all(Array.from({ length: 6 }, () => pay(loanId, 100_000)));
    assert.equal(six.filter((r) => r.status === 201).length, 5, six.map((r) => r.text).join(' | '));
    const refused = six.filter((r) => r.status !== 201);
    assert.equal(refused.length, 1);
    assert.ok(['OVERPAYMENT', 'LOAN_NOT_ACTIVE'].includes(refused[0].body.error.code), `refused for a valid reason: ${refused[0].text}`); // depends on whether the loan had closed yet
    d = await detail(loanId);
    assert.equal(d.loan.status, 'CLOSED');
    assert.equal(d.loan.summary.outstandingPaise, 0);
    assertConsistent(d);
    assert.equal((await db().collection('audit_events').where('type', '==', 'payment_recorded').get()).docs.filter((x) => x.data().meta.loanId === loanId && x.data().meta.closed).length, 1, 'closed exactly once');
  });

  await t.test('reversal: restores the ledger, reopens a closed loan, only once, only for senior staff', async () => {
    const { c, loanId } = await active();
    const p1 = expect(await pay(loanId, 500_000), 201);
    const rev = (paymentId, who = A, reason = 'Cheque bounced') => api('POST', `/api/admin/payments/${paymentId}/reverse`, { token: who.token, body: { reason } });
    expect(await rev(p1.paymentId, uw), 403, 'FORBIDDEN');
    expect(await rev(p1.paymentId, A, 'no'), 400, 'VALIDATION_ERROR');
    expect(await rev('nope'), 404, 'NOT_FOUND');
    expect(await rev(`pay_${'0'.repeat(24)}`), 404, 'NOT_FOUND');
    expect(await rev(p1.paymentId), 200);
    let d = await detail(loanId);
    assert.deepEqual(paid(d), [0, 0, 0, 0, 0, 0]);
    assert.equal(d.loan.summary.outstandingPaise, 1_300_000);
    assertConsistent(d);
    expect(await rev(p1.paymentId), 409, 'ALREADY_REVERSED');
    const list = expect(await api('GET', `/api/loans/${loanId}/payments`, { token: c.token }), 200).payments;
    assert.equal(list[0].status, 'reversed');
    expect(await pay(loanId, 10_000), 201);

    // reversing the payment that closed the loan reopens it
    const closing = expect(await pay(loanId, 1_300_000 - 10_000), 201);
    assert.equal(closing.closed, true);
    expect(await rev(closing.paymentId), 200);
    d = await detail(loanId);
    assert.equal(d.loan.status, 'ACTIVE');
    assert.equal(d.loan.summary.outstandingPaise, 1_300_000 - 10_000);
    assert.equal((await db().doc(`lending_profiles/${c.uid}`).get()).data().activeLoanId, loanId);
    const stored = (await db().doc(`loans/${loanId}`).get()).data();
    assert.ok(!stored.closedAt && stored.piiPurgeAt === null, 'retention clock stopped');
  });

  await t.test('reversal cannot reopen a loan when the customer already has another one', async () => {
    const { c, loanId } = await active();
    const closing = expect(await pay(loanId, 1_300_000), 201);
    expect(await api('POST', '/api/loans', { token: c.token, headers: idem(), body: L.applyBody(product.productId) }), 201);
    expect(await api('POST', `/api/admin/payments/${closing.paymentId}/reverse`, { token: A.token, body: { reason: 'Bank reversed the transfer' } }), 409, 'LOAN_REOPEN_BLOCKED');
    assert.equal((await detail(loanId)).loan.status, 'CLOSED', 'nothing changed');
  });

  await t.test('customer reads: schedule and payments, owner only', async () => {
    const { c, loanId } = await active();
    expect(await pay(loanId, 216_667), 201);
    const s = expect(await api('GET', `/api/loans/${loanId}/schedule`, { token: c.token }), 200);
    assert.equal(s.installments.length, 6);
    assert.deepEqual(Object.keys(s.installments[0]).sort(), ['dueDate', 'duePaise', 'n', 'paidPaise', 'status']);
    assert.deepEqual(Object.keys(s.summary).sort(), ['instalmentCount', 'nextDueDate', 'outstandingPaise', 'overdue', 'paidPaise']);
    L.assertNoLeak(s);
    const stranger = await customer(uniq('px'));
    for (const path of ['schedule', 'payments']) expect(await api('GET', `/api/loans/${loanId}/${path}`, { token: stranger.token }), 404, 'NOT_FOUND');
    const early = await customer(uniq('pe')); const l = await L.applied(h, early, product.productId);
    assert.deepEqual(expect(await api('GET', `/api/loans/${l.loanId}/schedule`, { token: early.token }), 200).installments, []);
  });

  await t.test('agents: portfolio, cash collection, handover — scoped to their own assigned loans', async () => {
    const a1 = await agent(uniq('agt_one')); const a2 = await agent(uniq('agt_two')); const off = await agent(uniq('agt_off'), 'suspended');
    const { loanId } = await active(); const other = await active();
    const assign = (id, agentId, who = A) => api('POST', `/api/admin/loans/${id}/assign-agent`, { token: who.token, body: { agentId } });
    expect(await assign(loanId, a1.uid, uw), 403, 'FORBIDDEN');
    expect(await assign(loanId, 'nope'), 400, 'VALIDATION_ERROR');
    expect(await assign(loanId, 'no_such_agent_x'), 422, 'UNKNOWN_AGENT');
    expect(await assign(loanId, off.uid), 422, 'UNKNOWN_AGENT'); // suspended agents cannot be assigned
    expect(await assign(loanId, a1.uid), 200);
    expect(await assign(other.loanId, a2.uid), 200);
    const approvedLoan = await L.approvedLoan(h, A, await customer(uniq('pa')), product.productId);
    expect(await assign(approvedLoan, a1.uid), 409, 'LOAN_NOT_ACTIVE');

    const port = expect(await api('GET', '/api/agent/portfolio', { token: a1.token }), 200);
    assert.deepEqual(port.loans.map((l) => l.loanId), [loanId], 'only their own loans');
    assert.match(port.loans[0].phoneMasked, /^XXXXXX\d{4}$/);
    assert.equal(port.loans[0].borrowerName, 'Priya Sharma');
    assert.deepEqual(Object.keys(port.loans[0]).sort(), ['borrowerName', 'loanId', 'nextDueDate', 'outstandingPaise', 'overdue', 'phoneMasked']);
    L.assertNoLeak(port);
    expect(await api('GET', '/api/agent/portfolio', { token: off.token }), 401);
    expect(await api('GET', '/api/agent/portfolio', { token: A.token }), 403, 'FORBIDDEN'); // an admin token is not an agent's
    expect(await api('GET', '/api/agent/portfolio'), 401);

    const cash = (who, body, headers = idem()) => api('POST', '/api/agent/payments/cash', { token: who.token, body, headers });
    expect(await cash(a1, { loanId, amountPaise: 50_000 }, {}), 400, 'IDEMPOTENCY_KEY_REQUIRED');
    expect(await cash(a2, { loanId, amountPaise: 50_000 }), 404, 'NOT_FOUND'); // not their loan: indistinguishable from a missing one
    expect(await cash(a1, { loanId: other.loanId, amountPaise: 50_000 }), 404, 'NOT_FOUND');
    for (const bad of [{ loanId, amountPaise: 0 }, { loanId, amountPaise: 10.5 }, { loanId: 'x', amountPaise: 10 }, { loanId, amountPaise: 10, extra: 1 }]) expect(await cash(a1, bad), 400, 'VALIDATION_ERROR');
    expect(await cash(a1, { loanId, amountPaise: 99_999_999 }), 422, 'OVERPAYMENT');

    const H = idem();
    const first = expect(await cash(a1, { loanId, amountPaise: 150_000 }, H), 201);
    assert.deepEqual(Object.keys(first).sort(), ['amountPaise', 'closed', 'outstandingPaise', 'paymentId', 'receiptNo']);
    assert.equal(first.outstandingPaise, 1_150_000);
    assert.equal(expect(await cash(a1, { loanId, amountPaise: 150_000 }, H), 201).paymentId, first.paymentId, 'a retry returns the same receipt');
    assert.equal((await db().collection('loan_payments').where('loanId', '==', loanId).get()).size, 1, 'and records nothing twice');
    expect(await cash(a1, { loanId, amountPaise: 100_000 }, H), 422, 'IDEMPOTENCY_KEY_REUSED');
    expect(await cash(a1, { loanId, amountPaise: 50_000 }), 201);
    assert.equal((await db().doc(`agents/${a1.uid}`).get()).data().cashInHandPaise, 200_000);
    assert.equal((await api('GET', '/api/agent/portfolio', { token: a1.token })).body.cashInHandPaise, 200_000);

    const hov = (who, body) => api('POST', '/api/agent/handovers', { token: who.token, body });
    expect(await hov(a1, { amountPaise: 200_001 }), 422, 'EXCEEDS_CASH_IN_HAND');
    expect(await hov(a2, { amountPaise: 1 }), 422, 'EXCEEDS_CASH_IN_HAND');
    const h1 = expect(await hov(a1, { amountPaise: 120_000, note: 'Deposited at branch' }), 201);
    assert.match(h1.handoverId, /^hov_[a-f0-9]{24}$/);
    expect(await hov(a1, { amountPaise: 80_001 }), 422, 'EXCEEDS_CASH_IN_HAND'); // the pending handover is reserved
    const confirmH = (id, who = A) => api('POST', `/api/admin/handovers/${id}/confirm`, { token: who.token, body: {} });
    expect(await confirmH(h1.handoverId, uw), 403, 'FORBIDDEN');
    expect(await confirmH('nope'), 404, 'NOT_FOUND');
    assert.equal(expect(await confirmH(h1.handoverId), 200).status, 'received');
    assert.equal((await db().doc(`agents/${a1.uid}`).get()).data().cashInHandPaise, 80_000);
    expect(await confirmH(h1.handoverId), 409, 'ALREADY_RECEIVED');

    // reversing a cash payment takes it back out of the agent's cash in hand
    const cashPay = (await db().collection('loan_payments').where('loanId', '==', loanId).where('channel', '==', 'cash').get()).docs.map((d) => d.data()).find((p) => p.amountPaise === 50_000);
    expect(await api('POST', `/api/admin/payments/${cashPay.paymentId}/reverse`, { token: A.token, body: { reason: 'Receipt was mistyped' } }), 200);
    assert.equal((await db().doc(`agents/${a1.uid}`).get()).data().cashInHandPaise, 30_000);
  });

  await t.test('online: orders are created by the server, for amounts the server accepts', async () => {
    const { c, loanId } = await active();
    const order = (body, who = c, id = loanId) => api('POST', `/api/loans/${id}/payments/order`, { token: who.token, body });
    const dflt = expect(await order({}), 201);
    assert.deepEqual(Object.keys(dflt).sort(), ['amountPaise', 'closesAt', 'currency', 'gatewayOrderId', 'gatewayQrId', 'keyId', 'orderId', 'qrImageUrl', 'status', 'upi']);
    assert.equal(dflt.amountPaise, 216_667, 'defaults to what is due next');
    assert.equal(dflt.currency, 'INR');
    assert.match(dflt.orderId, /^ord_[a-f0-9]{24}$/);
    const stored = (await db().doc(`payment_orders/${dflt.orderId}`).get()).data();
    assert.deepEqual([stored.loanId, stored.uid, stored.status, stored.amountPaise], [loanId, c.uid, 'created', 216_667]);
    assert.ok(stored.expireAt, 'orders expire');
    assert.equal(expect(await order({ amountPaise: 50_000 }), 201).amountPaise, 50_000);
    expect(await order({ amountPaise: 1_300_001 }), 422, 'OVERPAYMENT');
    for (const bad of [{ amountPaise: 0 }, { amountPaise: 10.5 }, { amountPaise: '100' }, { extra: 1 }]) expect(await order(bad), 400, 'VALIDATION_ERROR');
    expect(await order({}, await customer(uniq('po'))), 404, 'NOT_FOUND');
    expect(await api('POST', `/api/loans/${loanId}/payments/order`, { body: {} }), 401);
    const waiting = await customer(uniq('pw')); const l = await L.applied(h, waiting, product.productId);
    expect(await order({}, waiting, l.loanId), 409, 'LOAN_NOT_ACTIVE');
  });

  await t.test('webhook: signature first; exactly once; anything unexplained is parked for staff, never lost or double-counted', async () => {
    const { c, loanId } = await active();
    const secret = config.payments.webhookSecret;
    const hook = (payload, { signature, eventId = uniq('evt_'), secretOverride, raw } = {}) => {
      const body = raw ?? JSON.stringify(payload);
      return fetch(`${h.base}/api/payments/webhook`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', ...(eventId ? { 'x-razorpay-event-id': eventId } : {}), 'x-razorpay-signature': signature ?? sign(secretOverride ?? secret, Buffer.from(body)) },
        body,
      }).then(async (r) => ({ status: r.status, body: await r.json().catch(() => ({})) }));
    };
    const captured = (gatewayOrderId, amount, id = uniq('pay_').padEnd(20, 'x'), status = 'captured') => ({ event: 'payment.captured', created_at: Math.floor(Date.now() / 1000), payload: { payment: { entity: { id, order_id: gatewayOrderId, amount, status } } } });
    const order = async (amountPaise) => expect(await api('POST', `/api/loans/${loanId}/payments/order`, { token: c.token, body: { amountPaise } }), 201);
    const outstanding = async () => (await detail(loanId)).loan.summary.outstandingPaise;

    const o1 = await order(216_667);
    const evt = captured(o1.gatewayOrderId, 216_667);
    // not signed, or signed wrongly: nothing happens
    const noSig = await fetch(`${h.base}/api/payments/webhook`, { method: 'POST', headers: { 'Content-Type': 'application/json', 'x-razorpay-event-id': 'evt_nosig_1' }, body: JSON.stringify(evt) });
    assert.equal(noSig.status, 401);
    assert.equal((await hook(evt, { signature: 'a'.repeat(64) })).status, 401);
    assert.equal((await hook(evt, { secretOverride: 'another-secret-entirely' })).status, 401);
    const raw = JSON.stringify(evt);
    const tampered = await hook(null, { raw: raw.replace('216667', '1'), signature: sign(secret, Buffer.from(raw)) });
    assert.equal(tampered.status, 401, 'a body changed after signing is rejected');
    assert.equal(await outstanding(), 1_300_000, 'rejected callbacks change nothing');

    assert.equal((await hook(evt, { eventId: 'bad id!' })).status, 400);
    assert.equal((await hook(evt, { eventId: null })).status, 400);
    assert.equal((await hook(null, { raw: 'not json' })).status, 400);
    assert.equal((await hook({ event: 'payment.captured', payload: {} })).status, 400);
    assert.equal((await hook(captured(o1.gatewayOrderId, 216_667, 'p'.repeat(10), 'failed'))).status, 400);
    assert.equal((await fetch(`${h.base}/api/payments/webhook`)).status, 404, 'only POST');

    const eventId = uniq('evt_ok_');
    const ok = await hook(evt, { eventId });
    assert.deepEqual([ok.status, ok.body.applied], [200, true]);
    const d = await detail(loanId);
    assert.deepEqual(paid(d).slice(0, 2), [216_667, 0]);
    const payments = (await db().collection('loan_payments').where('loanId', '==', loanId).get()).docs.map((x) => x.data());
    assert.deepEqual(payments.map((p) => [p.channel, p.recordedBy.role, p.status]), [['online', 'gateway', 'completed']]);
    assert.equal((await db().doc(`payment_orders/${o1.orderId}`).get()).data().status, 'paid');
    assert.equal((await db().doc(`webhook_events/${eventId}`).get()).data().status, 'applied');

    // the gateway delivers the same event again: acknowledged, not counted
    assert.equal((await hook(evt, { eventId })).body.duplicate, true);
    // a different event id for the same gateway payment: recognised, not counted again
    const again = await hook(evt, { eventId: uniq('evt_dup_') });
    assert.deepEqual([again.status, again.body.duplicate], [200, true]);
    // a second, different capture on the paid order: parked for staff (refund)
    assert.equal((await hook(captured(o1.gatewayOrderId, 216_667), { eventId: uniq('evt_2nd_') })).body.parked, true);
    assert.equal(await outstanding(), 1_300_000 - 216_667, 'counted once');
    assert.equal((await db().collection('loan_payments').where('loanId', '==', loanId).get()).size, 1);

    // unknown order, wrong amount, ignored event types
    const unknown = await hook(captured('order_does_not_exist', 5000));
    assert.equal(unknown.body.parked, true);
    const o2 = await order(100_000);
    const wrong = await hook(captured(o2.gatewayOrderId, 99_999));
    assert.equal(wrong.body.parked, true);
    assert.equal((await db().doc(`payment_orders/${o2.orderId}`).get()).data().status, 'needs_review', 'the order is held for staff, not paid');
    assert.deepEqual((await hook({ event: 'refund.processed', payload: {} })).body, { ok: true, ignored: true });
    assert.equal(await outstanding(), 1_300_000 - 216_667);

    // a payment captured after the loan was settled another way cannot be applied: parked, and staff are told
    const o3 = await order(100_000);
    expect(await pay(loanId, await outstanding()), 201); // closes the loan by bank transfer
    const late = await hook(captured(o3.gatewayOrderId, 100_000));
    assert.equal(late.body.parked, true);
    assert.equal((await detail(loanId)).loan.summary.paidPaise, 1_300_000, 'never over-allocated');
    const parked = (await db().collection('webhook_events').where('status', '==', 'needs_review').get()).docs.map((x) => x.data());
    assert.ok(parked.length >= 4 && parked.every((p) => p.reason && p.expireAt));
    assert.ok(parked.some((p) => p.reason === 'LOAN_NOT_ACTIVE') && parked.some((p) => p.reason === 'AMOUNT_MISMATCH') && parked.some((p) => p.reason === 'UNKNOWN_ORDER'));
    assert.ok((await db().collection('admin_inbox').where('type', '==', 'payment_needs_review').get()).size >= 4, 'staff are notified');
    L.assertNoLeak((await db().collection('audit_events').get()).docs.map((x) => x.data()));
  });

  await t.test('webhook: parallel deliveries of one event apply once', async () => {
    const { c, loanId } = await active();
    const o = expect(await api('POST', `/api/loans/${loanId}/payments/order`, { token: c.token, body: { amountPaise: 100_000 } }), 201);
    const body = JSON.stringify({ event: 'payment.captured', created_at: Math.floor(Date.now() / 1000), payload: { payment: { entity: { id: uniq('pay_').padEnd(20, 'z'), order_id: o.gatewayOrderId, amount: 100_000, status: 'captured' } } } });
    const eventId = uniq('evt_par_');
    const send = () => fetch(`${h.base}/api/payments/webhook`, { method: 'POST', headers: { 'Content-Type': 'application/json', 'x-razorpay-event-id': eventId, 'x-razorpay-signature': sign(config.payments.webhookSecret, Buffer.from(body)) }, body }).then((r) => r.status);
    const statuses = await Promise.all(Array.from({ length: 6 }, send));
    assert.deepEqual(statuses, Array(6).fill(200));
    assert.equal((await db().collection('loan_payments').where('loanId', '==', loanId).get()).size, 1);
    assert.equal((await detail(loanId)).loan.summary.paidPaise, 100_000);
  });
});
