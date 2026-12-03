const test = require('node:test');
const assert = require('node:assert');
const { quote, dueDates, buildSchedule, allocate, carryForward, nominalApr } = require('../src/finance');
const golden = require('./fixtures/loan-golden.json');

const paise = (rupees) => Math.round(rupees * 100);
const sum = (a) => a.reduce((s, x) => s + x, 0);

// seeded PRNG so failures are reproducible
const rng = (seed) => () => ((seed = (seed * 1664525 + 1013904223) >>> 0) / 2 ** 32);

for (const [name, t] of [['6-month 30%', golden.sixMonth], ['12-month 36%', golden.twelveMonth]]) {
  test(`golden table: ${name} (all rows)`, () => {
    for (const r of t.rows) {
      const q = quote({ principalPaise: paise(r.principal), flatRateBps: t.flatRateBps, tenureMonths: t.tenureMonths });
      assert.equal(q.interestPaise, paise(r.interest), `interest ₹${r.principal}`);
      assert.equal(q.totalPayablePaise, paise(r.total), `total ₹${r.principal}`);
      assert.equal(q.instalments.length, t.tenureMonths);
      assert.equal(sum(q.instalments), q.totalPayablePaise, 'schedule sums exactly');
      assert.equal(Math.round(q.totalPayablePaise / t.tenureMonths), paise(r.emi), `displayed EMI ₹${r.principal}`);
      assert.ok(Math.max(...q.instalments) - Math.min(...q.instalments) <= 1, 'instalments differ by at most 1 paisa');
    }
  });
}

test('remainder paise go to the first instalments (₹13,000 / 6)', () => {
  const q = quote({ principalPaise: 1000000, flatRateBps: 3000, tenureMonths: 6 });
  assert.deepEqual(q.instalments, [216667, 216667, 216667, 216667, 216666, 216666]);
});

test('charges come from config, are deducted from the payout, interest stays on the principal', () => {
  const charges = [{ code: 'platform_charge', type: 'fixed', value: 50000 }, { code: 'service_charge', type: 'fixed', value: 5000 }];
  const q = quote({ principalPaise: 1000000, flatRateBps: 3000, tenureMonths: 6, charges });
  assert.equal(q.chargesPaise, 55000);
  assert.equal(q.netDisbursalPaise, 945000);
  assert.equal(q.totalPayablePaise, 1300000);
  assert.deepEqual(q.charges, [{ code: 'platform_charge', amountPaise: 50000 }, { code: 'service_charge', amountPaise: 5000 }]);
});

test('percent charge uses basis points, half-up; bad config rejected', () => {
  const q = quote({ principalPaise: 1000050, flatRateBps: 3000, tenureMonths: 6, charges: [{ code: 'p', type: 'percent', value: 250 }] });
  assert.equal(q.charges[0].amountPaise, 25001); // 1000050 × 2.5% = 25001.25
  assert.throws(() => quote({ principalPaise: 100000, flatRateBps: 3000, tenureMonths: 6, charges: [{ code: 'x', type: 'weird', value: 1 }] }), /unknown charge type/);
  assert.throws(() => quote({ principalPaise: 50000, flatRateBps: 3000, tenureMonths: 6, charges: [{ code: 'x', type: 'fixed', value: 50000 }] }), /exceed/);
});

test('input validation: no floats, no zero, unknown frequency', () => {
  const ok = { principalPaise: 100000, flatRateBps: 3000, tenureMonths: 6 };
  for (const bad of [{ principalPaise: 1000.5 }, { principalPaise: 0 }, { flatRateBps: 0 }, { tenureMonths: 0 }, { tenureMonths: 2.5 }, { frequency: 'weekly' }, { principalPaise: Number.MAX_SAFE_INTEGER }]) {
    assert.throws(() => quote({ ...ok, ...bad }), RangeError, JSON.stringify(bad));
  }
});

test('biweekly: twice the instalments, same total', () => {
  const m = quote({ principalPaise: 5000000, flatRateBps: 3000, tenureMonths: 6 });
  const b = quote({ principalPaise: 5000000, flatRateBps: 3000, tenureMonths: 6, frequency: 'biweekly' });
  assert.equal(b.instalments.length, 12);
  assert.equal(b.totalPayablePaise, m.totalPayablePaise);
  assert.equal(sum(b.instalments), b.totalPayablePaise);
});

test('APR is on the net payout and matches hand-computed values', () => {
  const base = { principalPaise: 1000000, flatRateBps: 3000, tenureMonths: 6 };
  const plain = quote(base).aprPercent;
  assert.ok(Math.abs(plain - 96.7) < 1, `6m/30% ≈ 96.7, got ${plain}`);
  assert.ok(Math.abs(quote({ ...base, flatRateBps: 3600, tenureMonths: 12 }).aprPercent - 61) < 1);
  assert.ok(quote({ ...base, charges: [{ code: 'c', type: 'fixed', value: 55000 }] }).aprPercent > plain + 15);
  assert.equal(nominalApr(100000, [100000], 12), 0); // no cost → 0%
});

test('property: random quotes always sum exactly and stay level', () => {
  const rand = rng(42);
  for (let i = 0; i < 5000; i++) {
    const principalPaise = (1 + Math.floor(rand() * 10_000_000)) * 100; // up to ₹1 crore
    const q = quote({
      principalPaise,
      flatRateBps: 1 + Math.floor(rand() * 10000),
      tenureMonths: 1 + Math.floor(rand() * 36),
      frequency: rand() < 0.5 ? 'monthly' : 'biweekly',
    });
    assert.equal(sum(q.instalments), q.totalPayablePaise);
    assert.ok(Math.max(...q.instalments) - Math.min(...q.instalments) <= 1);
    assert.ok(q.instalments.every((x, j, a) => j === 0 || x <= a[j - 1]), 'extra paise only at the front');
  }
});

test('dates: month-end clamping, leap year, year roll, biweekly', () => {
  assert.deepEqual(dueDates('2027-01-31', 'monthly', 3), ['2027-02-28', '2027-03-31', '2027-04-30']);
  assert.deepEqual(dueDates('2028-01-31', 'monthly', 1), ['2028-02-29']);
  assert.deepEqual(dueDates('2026-12-10', 'monthly', 6), ['2027-01-10', '2027-02-10', '2027-03-10', '2027-04-10', '2027-05-10', '2027-06-10']);
  assert.deepEqual(dueDates('2026-12-20', 'biweekly', 3), ['2027-01-04', '2027-01-19', '2027-02-03']);
  for (const bad of ['2027-02-30', '2027-13-01', 'nope', '2027-2-1']) assert.throws(() => dueDates(bad, 'monthly', 1), /invalid start date/);
  assert.throws(() => dueDates('2027-01-01', 'weekly', 1), /unknown frequency/);
});

test('buildSchedule pairs dates with instalments, all unpaid', () => {
  const q = quote({ principalPaise: 1000000, flatRateBps: 3000, tenureMonths: 6 });
  const s = buildSchedule('2026-12-10', 'monthly', q.instalments);
  assert.equal(s.length, 6);
  assert.deepEqual(s[0], { n: 1, dueDate: '2027-01-10', duePaise: 216667, paidPaise: 0 });
  assert.equal(s[5].dueDate, '2027-06-10');
});

test('allocation: oldest first, partial carries over, overpayment rejected', () => {
  const s = [1, 2, 3].map((n) => ({ n, dueDate: 'x', duePaise: 1000, paidPaise: 0 }));
  assert.deepEqual(allocate(s, 1500), [{ n: 1, amountPaise: 1000 }, { n: 2, amountPaise: 500 }]);
  s[0].paidPaise = 1000; s[1].paidPaise = 500;
  assert.deepEqual(allocate(s, 600), [{ n: 2, amountPaise: 500 }, { n: 3, amountPaise: 100 }]);
  assert.throws(() => allocate(s, 2000), /exceeds outstanding/);
  for (const bad of [0, -5, 1.5]) assert.throws(() => allocate(s, bad), RangeError);
});

test('property: allocations always equal the payment and never exceed what is due', () => {
  const rand = rng(7);
  for (let i = 0; i < 2000; i++) {
    const q = quote({ principalPaise: (1 + Math.floor(rand() * 100000)) * 100, flatRateBps: 3000, tenureMonths: 1 + Math.floor(rand() * 12) });
    const s = buildSchedule('2026-12-10', 'monthly', q.instalments);
    let owed = q.totalPayablePaise;
    while (owed > 0) {
      const pay = 1 + Math.floor(rand() * owed);
      const a = allocate(s, pay);
      assert.equal(sum(a.map((x) => x.amountPaise)), pay);
      for (const x of a) s[x.n - 1].paidPaise += x.amountPaise;
      assert.ok(s.every((r) => r.paidPaise <= r.duePaise));
      owed -= pay;
    }
    assert.ok(s.every((r) => r.paidPaise === r.duePaise), 'fully paid');
    assert.throws(() => allocate(s, 1), /exceeds outstanding/);
  }
});

test('carryForward: the unpaid rest of the oldest open instalment moves to the next one', () => {
  const s = [{ n: 1, duePaise: 1000, paidPaise: 1000 }, { n: 2, duePaise: 1000, paidPaise: 200 }, { n: 3, duePaise: 1000, paidPaise: 0 }];
  assert.deepEqual(carryForward(s, 300), { fromN: 2, toN: 3, amountPaise: 500 });
  const code = (fn) => { try { fn(); return null; } catch (e) { return e.code; } };
  assert.equal(code(() => carryForward(s, 800)), 'NOTHING_TO_CARRY', 'payment covers the instalment');
  assert.equal(code(() => carryForward(s, 0)), 'NOTHING_TO_CARRY', 'never without a payment');
  assert.equal(code(() => carryForward([{ n: 1, duePaise: 1000, paidPaise: 0 }], 10)), 'NO_NEXT_INSTALMENT');
  assert.equal(code(() => carryForward([{ n: 1, duePaise: 10, paidPaise: 10 }], 10)), 'NOTHING_TO_CARRY');
});
