// Bank-statement parsing and matching rules (no emulator).
process.env.NODE_ENV = 'test';
const test = require('node:test');
const assert = require('node:assert');
const { parseStatement, toPaise, toIsoDate, parseCsv } = require('../src/accounting/bankStatement');
const { classify } = require('../src/accounting/reconciliation.service');

test('amounts are read as text into integer paise', () => {
  assert.equal(toPaise('1,23,456.50'), 12345650);
  assert.equal(toPaise('₹ 500'), 50000);
  assert.equal(toPaise('Rs. 0.5'), 50);
  assert.equal(toPaise(''), 0);
  assert.equal(toPaise('12.345'), null);
  assert.equal(toPaise('abc'), null);
  assert.equal(toPaise('0.1') + toPaise('0.2'), 30, 'no floating-point drift');
});

test('dates in the formats banks use', () => {
  assert.equal(toIsoDate('2026-03-05'), '2026-03-05');
  assert.equal(toIsoDate('05/03/2026'), '2026-03-05');
  assert.equal(toIsoDate('5-3-26'), '2026-03-05');
  assert.equal(toIsoDate('05-Mar-2026'), '2026-03-05');
  assert.equal(toIsoDate('31/02/2026'), null);
  assert.equal(toIsoDate('Opening Balance'), null);
});

test('csv: quotes, commas, line breaks, BOM', () => {
  assert.deepEqual(parseCsv('﻿a,"b,c","d ""q"""\r\n"x\ny",2\r\n\r\n'), [['a', 'b,c', 'd "q"'], ['x\ny', '2']]);
});

test('a statement with a preamble, a narration and a reference column', () => {
  const { lines, skipped } = parseStatement([
    'HDFC BANK Statement of Account', 'Account No: XXXX1234', '',
    'Date,Narration,Chq./Ref.No.,Value Dt,Withdrawal Amt.,Deposit Amt.,Closing Balance',
    '05/03/26,"UPI-PRIYA SHARMA-ABCD1234567-pay",ABCD1234567,05/03/26,,"1,23,456.50",9',
    '06-Mar-2026,NEFT DR-UTR9999AAAA1-SPEEDMONEY,0000UTR9999AAAA1,06-Mar-2026,5000.00,,0',
    'Opening Balance,,,,,,100', '07/03/26,Interest,,07/03/26,,,5',
  ].join('\n'));
  assert.equal(skipped, 2);
  assert.deepEqual(lines.map((l) => [l.date, l.creditPaise, l.debitPaise]), [['2026-03-05', 12345650, 0], ['2026-03-06', 0, 500000]]);
  assert.ok(lines[0].tokens.includes('ABCD1234567'));
  assert.ok(lines[1].tokens.includes('UTR9999AAAA1') && lines[1].tokens.includes('0000UTR9999AAAA1'));
});

test('not a statement, or nothing in it', () => {
  assert.throws(() => parseStatement('hello,world\n1,2'), { code: 'UNRECOGNISED_STATEMENT' });
  assert.throws(() => parseStatement('Date,Credit,Debit\n,,'), { code: 'EMPTY_STATEMENT' });
});

test('matching: credits against payments, debits against payouts', () => {
  const ctx = {
    byRef: new Map([['ABCD1234567', { paymentId: 'pay_1', loanId: 'ln_1', amountPaise: 50000 }]]),
    utr: new Map([['UTR9999AAAA1', { loanId: 'ln_2', expectedPaise: 945000 }], ['UTR0000BBBB2', { loanId: 'ln_3' }]]),
  };
  const credit = (tokens, creditPaise) => ({ creditPaise, debitPaise: 0, tokens });
  const debit = (tokens, debitPaise) => ({ creditPaise: 0, debitPaise, tokens });
  assert.deepEqual(classify(credit(['ABCD1234567'], 50000), ctx), { status: 'matched', paymentId: 'pay_1', loanId: 'ln_1' });
  assert.equal(classify(credit(['ABCD1234567'], 49999), ctx).status, 'amount_mismatch');
  assert.equal(classify(credit(['ZZZZ00000001'], 50000), ctx).status, 'unmatched');
  assert.equal(classify(debit(['UTR9999AAAA1'], 945000), ctx).status, 'matched');
  assert.deepEqual(classify(debit(['UTR9999AAAA1'], 1), ctx), { status: 'amount_mismatch', loanId: 'ln_2', expectedPaise: 945000 });
  assert.equal(classify(debit(['UTR0000BBBB2'], 77), ctx).status, 'matched', 'no expected amount on record: matched by UTR alone');
  assert.equal(classify(debit(['NOPE00000001'], 77), ctx).status, 'unmatched');
});
