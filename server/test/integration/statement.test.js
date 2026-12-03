// Customer statement over a real loan (E10). npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq, idem } = require('../helpers/emu');
const L = require('../helpers/loans');

test('statement: own loan only, ledger agrees with payments, CSV download', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer } = h;
  const A = await admin('admin', `st-a-${uniq('x')}@loan-test.in`);
  const B = await admin('admin', `st-b-${uniq('x')}@loan-test.in`);
  const product = await L.newProduct(h, A);
  const c = await customer(uniq('st'));
  const loanId = await L.activeLoan(h, { starter: A, confirmer: B, verifier: A }, c, product.productId);
  expect(await api('POST', `/api/admin/loans/${loanId}/payments`, { token: A.token, headers: idem(), body: { amountPaise: 100000, channel: 'bank_transfer', reference: uniq('UTR') } }), 201);

  const s = expect(await api('GET', `/api/loans/${loanId}/statement`, { token: c.token }), 200);
  assert.equal(s.lines[0].type, 'disbursed');
  assert.ok(s.lines.some((l) => l.type === 'payment' && l.creditPaise === 100000));
  assert.equal(s.upcoming.length, 6, 'no instalment is due yet');
  assert.equal(s.totals.paidPaise, 100000);
  assert.equal(s.lines.at(-1).balancePaise, s.totals.balancePaise);

  const other = await customer(uniq('st2'));
  expect(await api('GET', `/api/loans/${loanId}/statement`, { token: other.token }), 404, 'NOT_FOUND');
  expect(await api('GET', `/api/loans/${loanId}/statement`), 401);

  const csv = await api('GET', `/api/loans/${loanId}/statement?format=csv`, { token: c.token });
  assert.equal(csv.status, 200);
  const text = typeof csv.body === 'string' ? csv.body : csv.text ?? '';
  assert.match(text, /^Date,Description,Debit \(INR\),Credit \(INR\),Balance \(INR\)/);
  assert.match(text, /1000\.00/);
});
