// Admin console support: overview counts (navigation badges) and the shared notification inbox. Run via: npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq } = require('../helpers/emu');
const L = require('../helpers/loans');

test('admin overview & notifications', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, db, config } = h;
  const adm = await admin('admin');
  const sup = await admin('support');
  const product = await L.newProduct(h, adm);
  const get = (path, who = sup) => api('GET', `/api/admin${path}`, { token: who.token });

  // The counts are global and other test files move their own loans concurrently, so a before/after delta is not
  // reliable; `>= 1` holds for certain while this test's own loan sits in that state.
  await t.test('overview: counts follow the loans through their states', async () => {
    const before = expect(await get('/overview'), 200);
    assert.deepEqual(Object.keys(before.byStatus), ['UNDER_REVIEW', 'APPROVED', 'ACTIVE', 'CLOSED', 'REJECTED', 'CANCELLED']);
    assert.equal(typeof before.policy.payoutSeparation, 'boolean');

    const c = await customer(uniq('ov'));
    const loan = await L.applied(h, c, product.productId);
    let o = expect(await get('/overview'), 200);
    assert.ok(o.byStatus.UNDER_REVIEW >= 1);

    await L.submittedKyc(h, c, loan.loanId);
    o = expect(await get('/overview'), 200);
    assert.ok(o.awaitingReview >= 1);

    expect(await api('POST', `/api/admin/loans/${loan.loanId}/approve`, { token: adm.token, body: {} }), 200);
    expect(await api('POST', `/api/loans/${loan.loanId}/bank`, { token: c.token, body: L.BANK }), 200);
    o = expect(await get('/overview'), 200);
    assert.ok(o.byStatus.APPROVED >= 1);
    assert.ok(o.bankToVerify >= 1);

    expect(await api('POST', `/api/admin/loans/${loan.loanId}/verify-bank`, { token: adm.token, body: {} }), 200);
  });

  await t.test('overview: ready for payout and overdue', async () => {
    const before = expect(await get('/overview'), 200);
    const c = await customer(uniq('ov2'));
    const loanId = await L.signedLoan(h, adm, c, product.productId, adm);
    let o = expect(await get('/overview'), 200);
    assert.ok(o.readyForPayout >= 1);

    expect(await api('POST', `/api/admin/loans/${loanId}/disbursement/start`, { token: adm.token, body: {} }), 200);
    config.payoutSeparation = false;
    expect(await api('POST', `/api/admin/loans/${loanId}/disbursement/confirm`, { token: adm.token, body: { utr: `U${Date.now()}XYZ9`, amountPaise: 945_000 } }), 200);
    o = expect(await get('/overview'), 200);
    assert.ok(o.byStatus.ACTIVE >= 1);
    await db().doc(`loans/${loanId}`).update({ 'summary.overdue': true });
    assert.ok(expect(await get('/overview'), 200).overdue >= 1);
  });

  await t.test('permissions: staff only', async () => {
    const c = await customer(uniq('ovx'));
    for (const path of ['/overview', '/notifications']) {
      expect(await get(path, c), 403, 'FORBIDDEN');
      expect(await api('GET', `/api/admin${path}`), 401);
    }
    expect(await api('POST', '/api/admin/notifications/read', { token: c.token, body: { all: true } }), 403, 'FORBIDDEN');
  });

  await t.test('notifications: new applications and submissions show up, link to the loan, and can be marked read', async () => {
    const c = await customer(uniq('nt'));
    const loan = await L.applied(h, c, product.productId);
    await L.submittedKyc(h, c, loan.loanId);
    const after = expect(await get('/notifications'), 200);
    assert.ok(after.unread >= 2);
    const mine = after.notifications.filter((n) => n.loanId === loan.loanId);
    assert.deepEqual(mine.map((n) => n.type).sort(), ['kyc_submitted', 'loan_submitted']);
    assert.ok(mine.every((n) => n.read === false && n.title && n.body && n.createdAt));
    for (const n of after.notifications) assert.deepEqual(Object.keys(n).sort(), ['body', 'createdAt', 'id', 'loanId', 'read', 'title', 'type']);
    L.assertNoLeak(after);

    expect(await api('POST', '/api/admin/notifications/read', { token: sup.token, body: { ids: [mine[0].id] } }), 200);
    const afterOne = expect(await get('/notifications'), 200).notifications.filter((n) => n.loanId === loan.loanId);
    assert.deepEqual(afterOne.map((n) => n.read).sort(), [false, true], 'exactly the one marked is read');
    for (const bad of [{}, { ids: [] }, { ids: ['x'] }, { ids: [mine[1].id], all: true }, { all: false }, { ids: [mine[1].id], extra: 1 }]) {
      expect(await api('POST', '/api/admin/notifications/read', { token: sup.token, body: bad }), 400, 'VALIDATION_ERROR');
    }
    expect(await api('POST', '/api/admin/notifications/read', { token: sup.token, body: { ids: ['A'.repeat(20)] } }), 404, 'NOT_FOUND');
    expect(await api('POST', '/api/admin/notifications/read', { token: sup.token, body: { all: true } }), 200);
    assert.ok(expect(await get('/notifications'), 200).notifications.filter((n) => n.loanId === loan.loanId).every((n) => n.read));
  });
});
