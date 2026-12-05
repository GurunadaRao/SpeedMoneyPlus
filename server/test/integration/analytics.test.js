// Admin Analytics overview (docs/analytics-plan.md step 1). Run via: npm run test:emu
// Test files share one emulator, so every number here is read for a product made only for this test.
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq, idem } = require('../helpers/emu');
const L = require('../helpers/loans');
const { istDate } = require('../../src/loans/common');
const { buckets, keyFor } = require('../../src/insights/analytics.service');

test('analytics buckets: days, 7-day weeks from the start, calendar months', () => {
  assert.deepEqual(buckets('2026-12-01', '2026-12-03', 'day'), ['2026-12-01', '2026-12-02', '2026-12-03']);
  assert.deepEqual(buckets('2026-01-01', '2026-01-20', 'week'), ['2026-01-01', '2026-01-08', '2026-01-15']);
  assert.deepEqual(buckets('2026-11-15', '2027-02-10', 'month'), ['2026-11-01', '2026-12-01', '2027-01-01', '2027-02-01']);
  assert.equal(keyFor('2026-01-14', '2026-01-01', 'week'), '2026-01-08');
  assert.equal(keyFor('2026-12-31', '2026-01-01', 'month'), '2026-12-01');
});

test('analytics overview', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, agent, db } = h;
  const A = await admin('admin', `an-a-${uniq('x')}@loan-test.in`);
  const B = await admin('admin', `an-b-${uniq('x')}@loan-test.in`);
  const uw = await admin('underwriter');
  const sup = await admin('support');
  const P = await L.newProduct(h, A);
  const Q = await L.newProduct(h, A);
  const today = istDate(new Date());
  const get = (q, who = uw) => api('GET', `/api/admin/analytics/overview?${new URLSearchParams(q)}`, { token: who.token });

  // two ₹10,000 / 6-month loans on P paid out today (₹9,450 each after ₹550 charges); ₹1,000 paid on the first, whose
  // first instalment (₹2,166.67) is made due today
  const loans = [];
  for (let i = 0; i < 2; i++) loans.push(await L.activeLoan(h, { starter: A, confirmer: B, verifier: A }, await customer(uniq('an')), P.productId));
  await db().doc(`loan_schedules/${loans[0]}/installments/1`).update({ dueDate: today });
  expect(await api('POST', `/api/admin/loans/${loans[0]}/payments`, { token: A.token, headers: idem(), body: { amountPaise: 100_000, channel: 'bank_transfer', reference: uniq('NEFT').toUpperCase().padEnd(12, 'X') } }), 201);

  await t.test('money out, money in, dues, the book, series and products for one day', async () => {
    const o = expect(await get({ from: today, to: today, productId: P.productId }), 200);
    assert.deepEqual([o.range, o.bucket, o.productId], [{ from: today, to: today, days: 1 }, 'day', P.productId]);
    const { previous: prevOut, ...out } = o.out;
    assert.deepEqual(out, { loansDisbursed: 2, principalPaise: 2_000_000, netPaidPaise: 1_890_000, chargesPaise: 110_000, avgTicketPaise: 1_000_000 });
    assert.equal(prevOut.loansDisbursed, 0);
    const { previous: prevIn, ...inn } = o.in;
    // flat rate: ₹3,000 interest of ₹13,000 payable, so 3/13 of each rupee collected is interest
    assert.deepEqual(inn, { collectedPaise: 100_000, payments: 1, byChannel: { bank_transfer: 100_000 }, interestPaise: 23_077, principalPaise: 76_923 });
    assert.equal(prevIn.collectedPaise, 0);
    assert.deepEqual(o.dues, { duePaise: 216_667, paidPaise: 100_000, efficiencyBps: 4615 });
    assert.deepEqual([o.book.activeLoans, o.book.outstandingPaise, o.book.overdueLoans, o.book.parBps], [2, 2_500_000, 0, 0]);
    assert.ok(o.book.upcoming30Paise >= o.book.upcoming7Paise && o.book.upcoming7Paise >= 0);
    assert.deepEqual(o.series, [{ start: today, netPaidPaise: 1_890_000, collectedPaise: 100_000 }]);
    assert.deepEqual(o.byProduct, [{ productId: P.productId, title: P.title, loansDisbursed: 2, netPaidPaise: 1_890_000, collectedPaise: 100_000, outstandingPaise: 2_500_000 }]);
    assert.ok(!JSON.stringify(o).includes('Priya'), 'no personal data');
  });

  await t.test('another product sees none of it; a long range is bucketed by month; the previous period is the one before', async () => {
    const q = expect(await get({ from: today, to: today, productId: Q.productId }), 200);
    assert.deepEqual([q.out.loansDisbursed, q.in.collectedPaise, q.book.activeLoans, q.dues.efficiencyBps, q.byProduct], [0, 0, 0, null, []]);
    const from = istDate(new Date(Date.now() - 200 * 864e5));
    const year = expect(await get({ from, to: today, productId: P.productId }), 200);
    assert.equal(year.bucket, 'month');
    assert.equal(year.series.reduce((s, b) => s + b.netPaidPaise, 0), 1_890_000);
    assert.equal(year.previousRange.to < from, true);
    const tomorrow = istDate(new Date(Date.now() + 864e5));
    const next = expect(await get({ from: tomorrow, to: tomorrow, productId: P.productId }), 200);
    assert.deepEqual([next.out.previous.netPaidPaise, next.in.previous.collectedPaise], [1_890_000, 100_000], 'today is the day before tomorrow');
  });

  await t.test('bad ranges and filters are refused; staff with reports access only', async () => {
    for (const bad of [{ from: today }, { from: '2026-12-05', to: '2026-12-01' }, { from: '2025-01-01', to: '2026-12-31' }, { from: today, to: today, productId: 'nope' }, { from: today, to: today, x: '1' }]) {
      expect(await get(bad), 400, 'VALIDATION_ERROR');
    }
    for (const who of [A, sup]) expect(await get({ from: today, to: today }, who), 200);
    for (const who of [await agent(uniq('ana')), await customer(uniq('anc'))]) expect(await get({ from: today, to: today }, who), 403, 'FORBIDDEN');
    assert.equal((await api('GET', `/api/admin/analytics/overview?from=${today}&to=${today}`)).status, 401);
  });
});
