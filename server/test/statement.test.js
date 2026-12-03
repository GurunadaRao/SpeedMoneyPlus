const test = require('node:test');
const assert = require('node:assert');
const { build } = require('../src/loans/statement.service');

const loan = { loanId: 'ln_x', terms: { principalPaise: 100000 }, quote: { chargesPaise: 2000 }, disbursement: { disbursedAt: new Date('2026-01-01T06:00:00Z') } };
const insts = [
  { n: 1, dueDate: '2026-02-01', duePaise: 60000, paidPaise: 60000 },
  { n: 2, dueDate: '2026-03-01', duePaise: 65000, paidPaise: 0, lateFeePaise: 5000, lateFeeAt: new Date('2026-03-10T06:00:00Z') },
  { n: 3, dueDate: '2026-09-01', duePaise: 60000, paidPaise: 0 },
];
const pays = [
  { paymentId: 'pay_1', receiptNo: 'R1', channel: 'cash', amountPaise: 60000, status: 'completed', createdAt: new Date('2026-02-02T06:00:00Z') },
  { paymentId: 'pay_2', receiptNo: 'R2', channel: 'upi', amountPaise: 10000, status: 'reversed', createdAt: new Date('2026-03-05T06:00:00Z'), reversedAt: new Date('2026-03-06T06:00:00Z') },
];

test('statement: chronological ledger with a running balance, reversals and late fees, future dues apart', () => {
  const s = build(loan, insts, pays, '2026-04-01');
  assert.deepEqual(s.lines.map((l) => l.type), ['disbursed', 'due', 'payment', 'due', 'payment', 'reversal', 'late_fee']);
  assert.deepEqual(s.lines.map((l) => l.balancePaise), [0, 60000, 0, 60000, 50000, 60000, 65000]);
  assert.equal(s.totals.balancePaise, 65000, 'instalment 2 plus its late fee is owed');
  assert.equal(s.totals.paidPaise, 60000, 'the reversed payment is not counted as paid');
  assert.deepEqual(s.upcoming, [{ n: 3, dueDate: '2026-09-01', duePaise: 60000, paidPaise: 0 }]);
  assert.equal(s.lines[0].note.netPaise, 98000);
});
