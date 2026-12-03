// Reports builder rules that need no emulator: validation and filtering.
process.env.NODE_ENV = 'test';
const test = require('node:test');
const assert = require('node:assert');
const { check, defSchema, matches, DATASETS } = require('../src/insights/reports.service');

const def = (over) => defSchema.parse({ dataset: 'payments', columns: ['paymentId'], ...over });

test('no dataset exposes a personal or banking field', () => {
  for (const [name, ds] of Object.entries(DATASETS)) {
    for (const key of Object.keys(ds.fields)) assert.ok(!/name|phone|email|aadhaar|pan|account|ifsc|address|dob|nominee|subject|description/i.test(key), `${name}.${key}`);
  }
});

test('definitions are checked against the dataset', () => {
  assert.doesNotThrow(() => check(def({ filters: [{ field: 'amountPaise', op: 'between', value: [1, 5] }, { field: 'channel', op: 'in', value: ['upi', 'cash'] }] })));
  const bad = (over, code) => assert.throws(() => check(def(over)), { code });
  bad({ columns: ['nope'] }, 'UNKNOWN_FIELD');
  bad({ filters: [{ field: 'amountPaise', op: 'contains', value: 'x' }] }, 'OPERATOR_NOT_ALLOWED');
  bad({ filters: [{ field: 'amountPaise', op: 'gt', value: '5' }] }, 'INVALID_FILTER_VALUE');
  bad({ filters: [{ field: 'amountPaise', op: 'between', value: [1] }] }, 'INVALID_FILTER_VALUE');
  bad({ filters: [{ field: 'channel', op: 'eq', value: ['a'] }] }, 'INVALID_FILTER_VALUE');
  bad({ filters: [{ field: 'createdAt', op: 'gte', value: '03/2026' }] }, 'INVALID_FILTER_VALUE');
  bad({ measures: [{ fn: 'count' }] }, 'MEASURES_NEED_GROUPBY');
  bad({ groupBy: 'channel', measures: [{ fn: 'sum', field: 'channel' }] }, 'MEASURE_NEEDS_NUMERIC_FIELD');
  assert.throws(() => defSchema.parse({ dataset: 'payments', columns: ['paymentId'], limit: 99999 }));
  assert.throws(() => defSchema.parse({ dataset: 'users', columns: ['x'] }));
  assert.throws(() => defSchema.parse({ dataset: 'payments', columns: ['paymentId'], where: 'x' }));
});

test('filter operators', () => {
  const m = (op, value, v) => matches(v, { op, value });
  assert.deepEqual([m('eq', 'a', 'a'), m('ne', 'a', 'b'), m('in', ['a', 'b'], 'b'), m('contains', 'UP', 'xupi'), m('gt', 5, 6), m('lte', 5, 5), m('between', [1, 3], 3), m('between', [1, 3], 4)], [true, true, true, true, true, true, true, false]);
  assert.equal(m('eq', null, null), false, 'a missing value never matches');
  assert.equal(m('ne', 'a', null), false);
});
