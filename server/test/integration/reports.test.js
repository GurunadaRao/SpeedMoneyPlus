// Reports builder (F20): run, group, export, save. Run via: npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq } = require('../helpers/emu');
const L = require('../helpers/loans');

const ref = () => uniq('REF').toUpperCase().padEnd(12, 'X');
const today = () => new Date(Date.now() + 19800e3).toISOString().slice(0, 10);

test('reports builder', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, db, config } = h;
  Object.assign(config, { devOtpBypass: true });
  Object.assign(config.policy, { otpResendCooldownSec: 0, otpMaxPerHour: 100000 });
  const A = await admin('admin', `rp-a-${uniq('x')}@loan-test.in`);
  const B = await admin('admin', `rp-b-${uniq('x')}@loan-test.in`);
  const C = await admin('admin', `rp-c-${uniq('x')}@loan-test.in`);
  const sup = await admin('support');
  const uw = await admin('underwriter');
  const product = await L.newProduct(h, A);
  const cust = await customer(uniq('rp'));
  const loanId = await L.signedLoan(h, C, cust, product.productId, C);
  expect(await api('POST', `/api/admin/loans/${loanId}/disbursement/start`, { token: A.token, body: {} }), 200);
  expect(await api('POST', `/api/admin/loans/${loanId}/disbursement/confirm`, { token: B.token, body: { utr: `U${Date.now()}${Math.random().toString(36).slice(2, 8)}`.toUpperCase(), amountPaise: 945_000 } }), 200);
  for (const [amountPaise, channel] of [[10_000, 'bank_transfer'], [25_050, 'upi'], [5_000, 'bank_transfer']]) {
    expect(await api('POST', `/api/admin/loans/${loanId}/payments`, { token: A.token, body: { amountPaise, channel, reference: ref() } }), 201);
  }
  const run = (body, who = sup, q = '') => api('POST', `/api/admin/reports/run${q}`, { token: who.token, body });
  const mine = { field: 'loanId', op: 'eq', value: loanId };

  await t.test('datasets: described for the builder, readable by support, nothing personal in them', async () => {
    const d = expect(await api('GET', '/api/admin/reports/datasets', { token: sup.token }), 200);
    assert.deepEqual(d.datasets.map((x) => x.key).sort(), ['collections', 'grievances', 'loans', 'messages', 'payments', 'rewards']);
    const pay = d.datasets.find((x) => x.key === 'payments');
    assert.deepEqual(pay.fields.find((f) => f.key === 'amountPaise'), { key: 'amountPaise', label: 'Amount', type: 'money', ops: ['eq', 'ne', 'gt', 'gte', 'lt', 'lte', 'between'] });
    assert.ok(!/phone|email|aadhaar|account|ifsc|address/i.test(JSON.stringify(d)));
    expect(await api('GET', '/api/admin/reports/datasets', { token: (await h.customer(uniq('c'))).token }), 403, 'FORBIDDEN');
  });

  await t.test('run: filter, sort, pick columns; money stays in paise in JSON', async () => {
    const r = expect(await run({ dataset: 'payments', columns: ['paymentId', 'amountPaise', 'channel', 'createdAt'], filters: [mine], sort: { field: 'amountPaise', dir: 'desc' } }), 200);
    assert.deepEqual(r.rows.map((x) => x.amountPaise), [25_050, 10_000, 5_000]);
    assert.deepEqual([r.total, r.truncated, r.rows[0].createdAt], [3, false, today()]);
    assert.deepEqual(Object.keys(r.rows[0]), ['paymentId', 'amountPaise', 'channel', 'createdAt']);
    const f = (filters) => run({ dataset: 'payments', columns: ['amountPaise'], filters: [mine, ...filters], sort: { field: 'amountPaise' } }).then((x) => x.body.rows?.map((y) => y.amountPaise));
    assert.deepEqual(await f([{ field: 'amountPaise', op: 'between', value: [5_001, 25_050] }]), [10_000, 25_050]);
    assert.deepEqual(await f([{ field: 'channel', op: 'in', value: ['upi', 'cash_deposit'] }]), [25_050]);
    assert.deepEqual(await f([{ field: 'channel', op: 'ne', value: 'upi' }]), [5_000, 10_000]);
    assert.deepEqual(await f([{ field: 'receiptNo', op: 'contains', value: 'rcpt-' }]), [5_000, 10_000, 25_050]);
    assert.deepEqual(await f([{ field: 'createdAt', op: 'between', value: [today(), today()] }]), [5_000, 10_000, 25_050]);
    assert.deepEqual(await f([{ field: 'createdAt', op: 'lte', value: '2020-01-01' }]), []);
    const limited = expect(await run({ dataset: 'payments', columns: ['amountPaise'], filters: [mine], limit: 2 }), 200);
    assert.deepEqual([limited.rows.length, limited.total], [2, 3]);
  });

  await t.test('group by: counts and sums per group, sorted by a measure', async () => {
    const r = expect(await run({ dataset: 'payments', columns: ['channel'], filters: [mine], groupBy: 'channel', measures: [{ fn: 'count' }, { fn: 'sum', field: 'amountPaise' }, { fn: 'max', field: 'amountPaise' }], sort: { field: 'sum_amountPaise', dir: 'desc' } }), 200);
    assert.deepEqual(r.rows, [{ channel: 'bank_transfer', count: 2, sum_amountPaise: 15_000, max_amountPaise: 10_000 }, { channel: 'upi', count: 1, sum_amountPaise: 25_050, max_amountPaise: 25_050 }].sort((a, b) => b.sum_amountPaise - a.sum_amountPaise));
    assert.deepEqual(r.columns.map((c) => c.label), ['Channel', 'Count', 'sum of Amount', 'max of Amount']);
    const avg = expect(await run({ dataset: 'payments', columns: ['channel'], filters: [mine], groupBy: 'channel', measures: [{ fn: 'avg', field: 'amountPaise' }] }), 200);
    assert.equal(avg.rows.find((x) => x.channel === 'bank_transfer').avg_amountPaise, 7_500);
    assert.deepEqual(expect(await run({ dataset: 'payments', columns: ['channel'], filters: [mine], groupBy: 'channel' }), 200).rows.map((x) => x.count).sort(), [1, 2], 'no measures: a count per group');
  });

  await t.test('loans dataset: derived columns come from the nested loan', async () => {
    const r = expect(await run({ dataset: 'loans', columns: ['loanId', 'status', 'product', 'principalPaise', 'outstandingPaise', 'paidPaise', 'overdue', 'disbursedAt'], filters: [{ field: 'loanId', op: 'eq', value: loanId }] }), 200);
    assert.equal(r.rows.length, 1);
    assert.deepEqual([r.rows[0].status, r.rows[0].principalPaise, r.rows[0].paidPaise, r.rows[0].overdue, r.rows[0].disbursedAt], ['ACTIVE', 1_000_000, 40_050, false, today()]);
    assert.equal(r.rows[0].outstandingPaise, 1_300_000 - 40_050);
    assert.ok(r.rows[0].product);
    assert.ok(!JSON.stringify(r).includes(cust.uid), 'the customer id is only there when asked for');
  });

  await t.test('CSV export: labelled headers, rupees for money, formula-safe', async () => {
    const res = await fetch(`${h.base}/api/admin/reports/run?format=csv`, { method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${sup.token}` }, body: JSON.stringify({ dataset: 'payments', columns: ['channel', 'amountPaise'], filters: [mine], sort: { field: 'amountPaise', dir: 'asc' } }) });
    assert.equal(res.status, 200);
    assert.match(res.headers.get('content-type'), /text\/csv/);
    assert.deepEqual((await res.text()).trim().split('\r\n'), ['Channel,Amount', 'bank_transfer,50.00', 'bank_transfer,100.00', 'upi,250.50']);
    assert.ok((await db().collection('audit_events').where('type', '==', 'report_run').get()).docs.some((d) => d.data().meta.csv === true && d.data().meta.rows === 3));
  });

  await t.test('invalid definitions are refused before any data is read', async () => {
    expect(await run({ dataset: 'payments', columns: ['nope'] }), 422, 'UNKNOWN_FIELD');
    expect(await run({ dataset: 'payments', columns: ['amountPaise'], filters: [{ field: 'amountPaise', op: 'contains', value: 'x' }] }), 422, 'OPERATOR_NOT_ALLOWED');
    expect(await run({ dataset: 'payments', columns: ['amountPaise'], filters: [{ field: 'amountPaise', op: 'gt', value: 'x' }] }), 422, 'INVALID_FILTER_VALUE');
    expect(await run({ dataset: 'payments', columns: ['amountPaise'], measures: [{ fn: 'count' }] }), 422, 'MEASURES_NEED_GROUPBY');
    expect(await run({ dataset: 'users', columns: ['phone'] }), 400, 'VALIDATION_ERROR');
    expect(await run({ dataset: 'payments', columns: ['amountPaise'], limit: 100000 }), 400, 'VALIDATION_ERROR');
    expect(await run({ dataset: 'payments', columns: [] }), 400, 'VALIDATION_ERROR');
    expect(await api('POST', '/api/admin/reports/run', { body: { dataset: 'payments', columns: ['amountPaise'] } }), 401);
  });

  await t.test('saved reports: staff save and update, anyone with report access runs them', async () => {
    const def = { name: 'Payments by channel', dataset: 'payments', columns: ['channel'], filters: [mine], groupBy: 'channel', measures: [{ fn: 'count' }] };
    expect(await api('POST', '/api/admin/reports', { token: sup.token, body: def }), 403, 'FORBIDDEN');
    expect(await api('POST', '/api/admin/reports', { token: uw.token, body: def }), 403, 'FORBIDDEN');
    expect(await api('POST', '/api/admin/reports', { token: A.token, body: { ...def, name: 'x' } }), 400, 'VALIDATION_ERROR');
    expect(await api('POST', '/api/admin/reports', { token: A.token, body: { ...def, columns: ['nope'] } }), 422, 'UNKNOWN_FIELD');
    const saved = expect(await api('POST', '/api/admin/reports', { token: A.token, body: def }), 201);
    assert.match(saved.rptId, /^rpt_[a-f0-9]{24}$/);
    assert.equal(saved.definition.groupBy, 'channel');
    assert.ok(expect(await api('GET', '/api/admin/reports', { token: sup.token }), 200).reports.some((r) => r.rptId === saved.rptId));
    assert.equal(expect(await api('GET', `/api/admin/reports/${saved.rptId}`, { token: sup.token }), 200).name, 'Payments by channel');
    const out = expect(await api('POST', `/api/admin/reports/${saved.rptId}/run`, { token: sup.token, body: {} }), 200);
    assert.deepEqual(out.rows.map((r) => r.count).sort(), [1, 2]);
    const upd = expect(await api('PUT', `/api/admin/reports/${saved.rptId}`, { token: A.token, body: { ...def, name: 'Payments by channel v2', groupBy: undefined, measures: [], columns: ['amountPaise'] } }), 200);
    assert.equal(upd.name, 'Payments by channel v2');
    assert.equal(expect(await api('POST', `/api/admin/reports/${saved.rptId}/run`, { token: sup.token, body: {} }), 200).rows.length, 3);
    expect(await api('PUT', `/api/admin/reports/rpt_${'0'.repeat(24)}`, { token: A.token, body: def }), 404, 'NOT_FOUND');
    expect(await api('GET', '/api/admin/reports/not-an-id', { token: sup.token }), 404, 'NOT_FOUND');
    expect(await api('POST', `/api/admin/reports/rpt_${'0'.repeat(24)}/run`, { token: sup.token, body: {} }), 404, 'NOT_FOUND');
  });
});
