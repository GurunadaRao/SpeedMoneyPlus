// Accounting maths (pure): classification, provisioning, accrual, the split of payments, and a balanced chart of accounts.
const test = require('node:test');
const assert = require('node:assert');
const { positionOf, postAccounts, bucketOf } = require('../src/accounting/accounting.service');

// ₹10,000 over 6 months, ₹3,000 flat interest, ₹200 fees. Disbursed 2026-01-01 (IST); due on the 1st of each month.
const loan = (over = {}) => ({
  status: 'ACTIVE', terms: { principalPaise: 1_000_000, tenureMonths: 6 }, quote: { chargesPaise: 20_000, netDisbursalPaise: 980_000 },
  disbursement: { disbursedAt: new Date('2026-01-01T06:00:00Z') }, ...over,
});
const insts = (paid = [], over = {}) => [216667, 216667, 216667, 216667, 216666, 216666].map((due, i) => ({
  n: i + 1, dueDate: `2026-0${i + 2}-01`, duePaise: due, paidPaise: paid[i] ?? 0, status: (paid[i] ?? 0) >= due ? 'paid' : 'due', ...(over[i] || {}),
}));

test('bucket boundaries', () => {
  const a = { status: 'ACTIVE' };
  assert.deepEqual([0, 1, 30, 31, 60, 61, 90, 91, 455, 456, 1185, 1186].map((d) => bucketOf(d, a)),
    ['standard', 'sma0', 'sma0', 'sma1', 'sma1', 'sma2', 'sma2', 'substandard', 'substandard', 'doubtful', 'doubtful', 'loss']);
  assert.equal(bucketOf(500, { status: 'CLOSED' }), 'closed');
  assert.equal(bucketOf(500, { status: 'CLOSED', closedAs: 'written_off' }), 'written_off');
});

test('a loan that is up to date: parts of payments, accrual and receivables', () => {
  const p = positionOf(loan(), insts([216667, 216667]), '2026-03-15');
  assert.deepEqual([p.dpd, p.bucket, p.npa], [0, 'standard', false]);
  assert.equal(p.collectedPaise, 433_334);
  assert.equal(p.interestCollectedPaise, 100_000);
  assert.equal(p.principalOutstandingPaise, 666_666);
  assert.equal(p.interestAccruedPaise, Math.round((300_000 * 73) / 181)); // 73 of 181 days
  assert.equal(p.interestReceivablePaise, p.interestAccruedPaise - 100_000);
  assert.equal(p.provisionPaise, Math.round(666_666 * 0.004)); // standard 0.40%
  assert.equal(p.outstandingPaise, 1_300_000 - 433_334);
});

test('overdue 92 days is NPA: substandard provision on principal outstanding', () => {
  const p = positionOf(loan(), insts([216667]), '2026-06-01');
  assert.deepEqual([p.dpd, p.bucket, p.npa], [92, 'substandard', true]);
  assert.equal(p.principalOutstandingPaise, 833_333);
  assert.equal(p.provisionPaise, Math.round(833_333 * 0.1));
  assert.equal(p.outstandingPaise, 1_083_333);
});

test('write-off clears every remaining part and books the expense', () => {
  const rows = insts([216667], {}).map((i, k) => (k ? { ...i, status: 'written_off', writtenOffPaise: i.duePaise } : i));
  const p = positionOf(loan({ status: 'CLOSED', closedAs: 'written_off' }), rows, '2026-06-01');
  assert.equal(p.writtenOffPaise, 1_083_333);
  assert.deepEqual([p.principalOutstandingPaise, p.interestReceivablePaise, p.lateFeeReceivablePaise, p.outstandingPaise, p.bucket], [0, 0, 0, 0, 'written_off']);
  assert.equal(p.interestAccruedPaise, 300_000, 'all interest was recognised, then written off');
});

test('late fees are income when charged; a waiver of principal is a loss', () => {
  const fee = positionOf(loan(), insts([], [{}, { lateFeePaise: 25_000, duePaise: 241_667 }]), '2026-03-15');
  assert.equal(fee.lateFeesChargedPaise, 25_000);
  assert.equal(fee.lateFeeReceivablePaise, 25_000);
  const waived = positionOf(loan(), [{ n: 1, dueDate: '2026-07-01', duePaise: 900_000, paidPaise: 0, status: 'due' }], '2026-03-15');
  assert.equal(waived.waiverLossPaise, 100_000);
  assert.equal(waived.principalOutstandingPaise, 900_000);
  assert.equal(waived.interestAccruedPaise, 0);
});

test('the chart always balances, GST is taken out of fee income, agent cash is its own asset', () => {
  const ps = [positionOf(loan(), insts([216667, 216667]), '2026-03-15'), positionOf(loan(), insts([216667]), '2026-06-01')];
  const a = postAccounts(ps, 50_000);
  assert.equal(Object.values(a).reduce((s, v) => s + v, 0), 0);
  assert.equal(a['2300'], -Math.round((40_000 * 1800) / 11800));
  assert.equal(a['4200'], -(40_000 - Math.round((40_000 * 1800) / 11800)));
  assert.equal(a['1300'], 50_000);
  assert.equal(a['1100'], 433_334 + 216_667 - 50_000 - 1_960_000);
  assert.equal(a['5100'], -a['2100']);
});
