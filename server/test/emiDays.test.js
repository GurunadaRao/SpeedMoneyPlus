// EMI days set by the office + the customer's "this month / next month" choice → the due dates of the schedule.
process.env.NODE_ENV = 'test';
const test = require('node:test');
const assert = require('node:assert');
const { dueDatesOnDays, buildSchedule } = require('../src/finance');
const { firstDueRule } = require('../src/loans/agreement.service');

test('monthly, this month: EMI day still ahead in the payout month → that day; on or after it → next month', () => {
  assert.deepStrictEqual(dueDatesOnDays('2026-12-12', 'monthly', 3, [15], 'this_month'), ['2026-12-15', '2027-01-15', '2027-02-15']);
  assert.deepStrictEqual(dueDatesOnDays('2026-12-15', 'monthly', 1, [15], 'this_month'), ['2027-01-15'], 'paid out ON the EMI day: never due the same day');
  assert.deepStrictEqual(dueDatesOnDays('2026-12-20', 'monthly', 2, [15], 'this_month'), ['2027-01-15', '2027-02-15']);
});

test('monthly, next month: always the EMI day of the following month, across the year end', () => {
  assert.deepStrictEqual(dueDatesOnDays('2026-12-01', 'monthly', 3, [5], 'next_month'), ['2027-01-05', '2027-02-05', '2027-03-05']);
  assert.deepStrictEqual(dueDatesOnDays('2026-12-31', 'monthly', 2, [28], 'next_month'), ['2027-01-28', '2027-02-28'], 'day 28 exists in February');
});

test('every 15 days: two EMI days a month, in order; this month starts at the next one still ahead', () => {
  assert.deepStrictEqual(dueDatesOnDays('2026-12-02', 'biweekly', 4, [5, 20], 'this_month'), ['2026-12-05', '2026-12-20', '2027-01-05', '2027-01-20']);
  assert.deepStrictEqual(dueDatesOnDays('2026-12-12', 'biweekly', 3, [5, 20], 'this_month'), ['2026-12-20', '2027-01-05', '2027-01-20']);
  assert.deepStrictEqual(dueDatesOnDays('2026-12-25', 'biweekly', 2, [5, 20], 'this_month'), ['2027-01-05', '2027-01-20'], 'both days passed → next month');
  assert.deepStrictEqual(dueDatesOnDays('2026-12-02', 'biweekly', 3, [20, 5], 'next_month'), ['2027-01-05', '2027-01-20', '2027-02-05'], 'days in any order');
});

test('bad plans are refused, never guessed', () => {
  assert.throws(() => dueDatesOnDays('2026-12-01', 'monthly', 1, [5, 20], 'this_month'), /invalid EMI days/);
  assert.throws(() => dueDatesOnDays('2026-12-01', 'biweekly', 1, [5], 'this_month'), /invalid EMI days/);
  assert.throws(() => dueDatesOnDays('2026-12-01', 'biweekly', 1, [5, 5], 'this_month'), /invalid EMI days/);
  assert.throws(() => dueDatesOnDays('2026-12-01', 'monthly', 1, [31], 'this_month'), /invalid EMI days/);
  assert.throws(() => dueDatesOnDays('2026-12-01', 'monthly', 1, [5], 'someday'), /invalid EMI start/);
});

test('buildSchedule follows the plan; without one (older signed loans) it keeps the old rule', () => {
  const plan = buildSchedule('2026-12-12', 'monthly', [100, 100], { days: [15], start: 'this_month' });
  assert.deepStrictEqual(plan.map((i) => i.dueDate), ['2026-12-15', '2027-01-15']);
  assert.deepStrictEqual(buildSchedule('2026-12-12', 'monthly', [100], null).map((i) => i.dueDate), ['2027-01-12']);
});

test('the signed first-EMI rule says exactly what will happen', () => {
  assert.match(firstDueRule({ start: 'this_month', days: [15] }), /15th of every month.*15th of the month the money is paid out, if it is paid out before the 15th; otherwise the 15th of the next month/);
  assert.match(firstDueRule({ start: 'next_month', days: [1] }), /1st of every month.*1st of the month after/);
  assert.match(firstDueRule({ start: 'this_month', days: [2, 22] }), /twice a month, on the 2nd and the 22nd/);
  assert.match(firstDueRule(null), /One instalment period after the disbursement date/);
});
