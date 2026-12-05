// Phase 4 M6/M7: customers, KPIs, collections series, audit viewer, job monitor, runtime config. Run via: npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq } = require('../helpers/emu');
const L = require('../helpers/loans');

test('insights & operations (M6/M7)', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, db, config } = h;
  Object.assign(config, { devOtpBypass: true });
  Object.assign(config.policy, { otpResendCooldownSec: 0, otpMaxPerHour: 100000 });
  const sa = await admin('super_admin');
  const A = await admin('admin', `ins-a-${uniq('x')}@loan-test.in`);
  const B = await admin('admin', `ins-b-${uniq('x')}@loan-test.in`);
  const C = await admin('admin', `ins-c-${uniq('x')}@loan-test.in`);
  const uw = await admin('underwriter');
  const sup = await admin('support');
  const product = await L.newProduct(h, A);
  const get = (path, who = A) => api('GET', `/api/admin${path}`, { token: who.token });

  const cust = await customer(uniq('ins'));
  const loanId = await L.signedLoan(h, C, cust, product.productId, C);
  expect(await api('POST', `/api/admin/loans/${loanId}/disbursement/start`, { token: A.token, body: {} }), 200);
  expect(await api('POST', `/api/admin/loans/${loanId}/disbursement/confirm`, { token: B.token, body: { utr: `U${Date.now()}${Math.random().toString(36).slice(2, 8)}`.toUpperCase(), amountPaise: 945_000 } }), 200);
  expect(await api('POST', `/api/admin/loans/${loanId}/payments`, { token: A.token, body: { amountPaise: 216_667, channel: 'upi', reference: uniq('REF').toUpperCase().padEnd(12, 'X') } }), 201);

  await t.test('customers: list and detail are masked and permissioned', async () => {
    const list = expect(await get('/customers?limit=50', sup), 200);
    assert.ok(list.customers.every((c) => c.phoneMasked === null || /^XXXXXX\d{4}$/.test(c.phoneMasked)));
    const d = expect(await get(`/customers/${cust.uid}`, sup), 200);
    assert.equal(d.loans.length, 1);
    assert.deepEqual([d.totals.open, d.totals.outstandingPaise, d.totals.paidPaise], [1, 1_300_000 - 216_667, 216_667]);
    assert.ok(!JSON.stringify(d).match(/aadhaar|"pan"/i), 'no identifiers');
    // phone search: the admin types 10 digits, the index is keyed +91…
    const phone = (await db().doc(`users/${cust.uid}`).get()).data().phone;
    await db().doc(`phone_index/${phone}`).set({ uid: cust.uid });
    assert.deepEqual(expect(await get(`/customers?phone=${phone.slice(-10)}`, sup), 200).customers.map((c) => c.uid), [cust.uid]);
    expect(await get('/customers/nobody-here', sup), 404, 'NOT_FOUND');
    expect(await get(`/customers/${sup.adminId}`, sup), 404, 'NOT_FOUND'); // staff are not customers
    assert.equal((await get('/customers?limit=0', sup)).status, 400);
    assert.equal((await get('/customers?bogus=1', sup)).status, 400);
    expect(await api('GET', '/api/admin/customers', { token: cust.token }), 403, 'FORBIDDEN');
    expect(await api('GET', '/api/admin/customers'), 401);
  });

  await t.test('kpis and the collections series agree with the ledger', async () => {
    const k = expect(await get('/analytics/kpis', sup), 200);
    assert.ok(k.portfolio.activeLoans >= 1 && k.portfolio.disbursedPaise >= 1_000_000);
    assert.ok(k.portfolio.outstandingPaise >= 1_300_000 - 216_667 && k.portfolio.collectedPaise >= 216_667);
    assert.ok(k.today.collectedPaise >= 216_667 && k.today.byChannel.upi >= 216_667);
    assert.ok(k.portfolio.parBps >= 0 && k.portfolio.parBps <= 10000);
    // live repayment stream: newest first, completed only, no customer personal data
    assert.ok(k.recentPayments.length >= 1 && k.recentPayments.length <= 8);
    assert.deepEqual(Object.keys(k.recentPayments[0]).sort(), ['amountPaise', 'at', 'channel', 'loanId', 'paymentId', 'receiptNo']);
    const times = k.recentPayments.map((p) => p.at);
    assert.deepEqual(times, [...times].sort().reverse());
    const today = new Date(Date.now() + 5.5 * 3600e3).toISOString().slice(0, 10);
    const s = expect(await get(`/analytics/collections?from=${today}&to=${today}`, sup), 200).series;
    assert.deepEqual(s.map((r) => r.date), [today]);
    assert.ok(s[0].totalPaise >= 216_667 && s[0].count >= 1);
    for (const bad of ['', '?from=2026-01-01', `?from=${today}&to=2020-01-01`, '?from=2026-01-01&to=2027-01-01', '?from=x&to=y']) assert.equal((await get(`/analytics/collections${bad}`, sup)).status, 400, bad);
    expect(await get('/analytics/kpis', cust), 403, 'FORBIDDEN');
  });

  await t.test('audit trail: filters, paging, csv export, permission', async () => {
    expect(await get('/audit', sup), 403, 'FORBIDDEN');
    expect(await get('/audit', uw), 403, 'FORBIDDEN');
    const all = expect(await get('/audit?limit=5'), 200);
    assert.equal(all.events.length, 5);
    assert.ok(all.nextCursor);
    const page2 = expect(await get(`/audit?limit=5&cursor=${all.nextCursor}`), 200);
    assert.ok(page2.events.every((e) => !all.events.some((x) => x.id === e.id)), 'pages do not overlap');
    const typed = expect(await get('/audit?type=payment_recorded&limit=50'), 200);
    assert.ok(typed.events.length >= 1 && typed.events.every((e) => e.type === 'payment_recorded'));
    const by = expect(await get(`/audit?uid=${A.adminId}&limit=50`), 200);
    assert.ok(by.events.length >= 1 && by.events.every((e) => e.uid === A.adminId));
    assert.equal((await get(`/audit?type=payment_recorded&uid=${A.adminId}`)).status, 400, 'one filter at a time');
    assert.equal((await get('/audit?type=Bad Type!')).status, 400);
    const csv = await fetch(`${h.base}/api/admin/audit?format=csv&type=payment_recorded`, { headers: { Authorization: `Bearer ${A.token}` } });
    assert.equal(csv.status, 200);
    assert.match(csv.headers.get('content-type'), /text\/csv/);
    const text = await csv.text();
    assert.match(text.split('\r\n')[0], /^at,type,actor,details,id$/);
    assert.ok(text.includes('payment_recorded'));
    L.assertNoLeak(all.events);
  });

  await t.test('jobs are monitored: runs and failures are recorded; only the super admin sees them', async () => {
    const jobs = require('../../src/jobs');
    await jobs.run('dueSoonScan');
    const r = expect(await get('/system/jobs', sa), 200);
    const j = r.jobs.find((x) => x.name === 'dueSoonScan');
    assert.deepEqual([j.state, j.runs >= 1, j.failures], ['healthy', true, 0]);
    assert.ok(r.jobs.some((x) => x.state === 'never_ran'), 'jobs that never ran are shown, not hidden');
    const ops = require('../../src/ops/ops.service');
    await assert.rejects(ops.tracked('boom_job', async () => { throw new Error('kaput'); }), /kaput/);
    const failing = (await ops.jobHealth([['boom_job', 1000]])).jobs[0];
    assert.deepEqual([failing.state, failing.lastError, failing.failures], ['failing', 'kaput', 1]);
    const stale = (await ops.jobHealth([['dueSoonScan', 1000]], new Date(Date.now() + 3600e3))).jobs[0];
    assert.equal(stale.state, 'stale');
    for (const who of [A, uw, sup]) expect(await get('/system/jobs', who), 403, 'FORBIDDEN');
  });

  await t.test('runtime config: flags and minimum versions are audited; the public endpoint serves them', async () => {
    const ops = require('../../src/ops/ops.service');
    const put = (path, body, who = sa) => api('PUT', `/api/admin/config${path}`, { token: who.token, body });
    expect(await put('/flags/maintenance', { enabled: true, reason: 'planned database upgrade' }, A), 403, 'FORBIDDEN');
    for (const bad of [{}, { enabled: 'yes', reason: 'long enough' }, { enabled: true }, { enabled: true, reason: 'x' }, { enabled: true, reason: 'long enough', extra: 1 }]) {
      assert.equal((await put('/flags/maintenance', bad)).status, 400, JSON.stringify(bad));
    }
    expect(await put('/flags/Bad-Name', { enabled: true, reason: 'long enough' }), 404, 'NOT_FOUND');
    expect(await put('/flags/maintenance', { enabled: true, reason: 'planned database upgrade' }), 200);
    expect(await put('/flags/new_ui_beta', { enabled: false, reason: 'staged rollout off' }), 200);
    expect(await put('/min-version', { app: 'customer', version: '1.4.0', reason: 'security fix required' }), 200);
    assert.equal((await put('/min-version', { app: 'customer', version: 'v1', reason: 'security fix required' })).status, 400);
    assert.equal((await put('/min-version', { app: 'toaster', version: '1.0.0', reason: 'security fix required' })).status, 400);
    ops.resetCache();
    const pub = await (await fetch(`${h.base}/api/config`)).json();
    assert.deepEqual([pub.maintenance, pub.flags.new_ui_beta, pub.minAppVersion.customer], [true, false, '1.4.0']);
    assert.equal(await ops.isEnabled('maintenance'), true);
    assert.equal(await ops.isEnabled('never_defined', true), true, 'unknown flags use the caller default');
    expect(await put('/flags/maintenance', { enabled: false, reason: 'upgrade finished' }), 200);
    ops.resetCache();
    assert.equal((await (await fetch(`${h.base}/api/config`)).json()).maintenance, false);
    const events = (await db().collection('audit_events').where('type', '==', 'config_flag_set').get()).docs.map((d) => d.data());
    assert.ok(events.length >= 3 && events.every((e) => e.uid === sa.adminId && e.meta.reason));
    expect(await api('GET', '/api/admin/config', { token: A.token }), 403, 'FORBIDDEN');
  });
});
