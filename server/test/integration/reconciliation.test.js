// Bank-statement reconciliation (C10–C12). Run via: npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq } = require('../helpers/emu');
const L = require('../helpers/loans');

const up = () => uniq('RC').toUpperCase().padEnd(14, '0').slice(0, 14);
const today = () => new Date(Date.now() + 19800e3).toISOString().slice(0, 10);
const dmy = (iso) => `${iso.slice(8)}/${iso.slice(5, 7)}/${iso.slice(0, 4)}`;
const HEAD = 'Date,Narration,Chq./Ref.No.,Withdrawal Amt.,Deposit Amt.,Closing Balance';

test('reconciliation: import, match, resolve, rematch', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, db, config } = h;
  Object.assign(config, { devOtpBypass: true });
  Object.assign(config.policy, { otpResendCooldownSec: 0, otpMaxPerHour: 100000 });
  const A = await admin('admin', `rc-a-${uniq('x')}@loan-test.in`);
  const B = await admin('admin', `rc-b-${uniq('x')}@loan-test.in`);
  const C = await admin('admin', `rc-c-${uniq('x')}@loan-test.in`);
  const sup = await admin('support');
  const product = await L.newProduct(h, A);
  const label = `HDFC ${uniq('a').slice(0, 8)}`;

  const payUtr = `U${Date.now()}${Math.random().toString(36).slice(2, 8)}`.toUpperCase();
  const cust = await customer(uniq('rc'));
  const loanId = await L.signedLoan(h, C, cust, product.productId, C);
  expect(await api('POST', `/api/admin/loans/${loanId}/disbursement/start`, { token: A.token, body: {} }), 200);
  expect(await api('POST', `/api/admin/loans/${loanId}/disbursement/confirm`, { token: B.token, body: { utr: payUtr, amountPaise: 945_000 } }), 200);
  const record = async (amountPaise, reference) => expect(await api('POST', `/api/admin/loans/${loanId}/payments`, { token: A.token, body: { amountPaise, channel: 'bank_transfer', reference } }), 201);
  const csv = (rows) => [HEAD, ...rows].join('\n');
  const upload = (body, who = A, q = `?label=${encodeURIComponent(label)}`) => api('POST', `/api/admin/reconciliation/imports${q}`, { token: who.token, raw: body, headers: { 'Content-Type': 'text/csv' } });
  const d = dmy(today());

  const refOk = up(); const refMis = up(); const refLow = up().toLowerCase(); const refLater = up();
  await record(10_000, refOk);
  await record(20_000, refMis);
  await record(15_000, refLow); // staff typed it in lower case
  const missing = up(); // recorded, but the bank never showed it
  await record(5_000, missing);
  let first;

  await t.test('import: matches by reference and amount, flags the rest, keeps no raw files twice', async () => {
    const body = csv([
      `${d},UPI-CUSTOMER-${refOk},${refOk},,100.00,1`,
      `${d},NEFT-${refMis},${refMis},,250.00,2`,
      `${d},IMPS-${refLow.toUpperCase()},,,150.00,3`,
      `${d},NEFT FROM SOMEONE ${refLater},${refLater},,300.00,4`,
      `${d},NEFT DR ${payUtr} SPEEDMONEY,${payUtr},9450.00,,5`,
      `${d},NEFT DR UNKNOWN0000009,UNKNOWN0000009,10.00,,6`,
      `Opening balance,,,,,7`,
    ]);
    expect(await upload(body, sup), 403, 'FORBIDDEN');
    expect(await upload('', A), 400, 'EMPTY_BODY');
    expect(await upload('just,some\ntext,here', A), 422, 'UNRECOGNISED_STATEMENT');
    expect(await api('POST', '/api/admin/reconciliation/imports', { token: A.token, body: { a: 1 } }), 400, 'EMPTY_BODY');
    expect(await upload(body, A, '?label=%3Cscript%3E'), 400, 'VALIDATION_ERROR');
    first = expect(await upload(body), 201);
    assert.deepEqual(first.counts, { matched: 3, amount_mismatch: 1, unmatched: 2, duplicate: 0, linked: 0, ignored: 0 });
    assert.deepEqual([first.skipped, first.creditPaise, first.debitPaise, first.from], [1, 80_000, 946_000, today()]);
    assert.ok(first.missingInStatement.some((p) => p.reference === missing && p.amountPaise === 5_000));
    assert.ok(!first.missingInStatement.some((p) => p.reference === refOk), 'a confirmed payment is not missing');
    expect(await upload(body), 409, 'DUPLICATE_IMPORT');
  });

  await t.test('view: lines with their status, filter by status, staff read access', async () => {
    const all = expect(await api('GET', `/api/admin/reconciliation/imports/${first.impId}`, { token: A.token }), 200);
    assert.equal(all.lines.length, 6);
    assert.deepEqual(all.lines.map((l) => l.status), ['matched', 'amount_mismatch', 'matched', 'unmatched', 'matched', 'unmatched']);
    assert.equal(all.lines[1].expectedPaise, 20_000);
    assert.ok(all.lines[0].paymentId.startsWith('pay_') && all.lines[4].loanId === loanId);
    const only = expect(await api('GET', `/api/admin/reconciliation/imports/${first.impId}?status=unmatched`, { token: A.token }), 200);
    assert.deepEqual(only.lines.map((l) => l.n), [4, 6]);
    expect(await api('GET', `/api/admin/reconciliation/imports/${first.impId}`, { token: sup.token }), 403, 'FORBIDDEN');
    expect(await api('GET', `/api/admin/reconciliation/imports/imp_${'0'.repeat(24)}`, { token: A.token }), 404, 'NOT_FOUND');
    assert.ok(expect(await api('GET', '/api/admin/reconciliation/imports', { token: A.token }), 200).imports.some((i) => i.impId === first.impId));
  });

  await t.test('an overlapping statement does not count the same lines twice', async () => {
    const again = expect(await upload(csv([`${d},UPI-CUSTOMER-${refOk},${refOk},,100.00,1`, `${d},NEFT NEW ${up()},${up()},,42.00,2`]), A), 201);
    assert.equal(again.counts.duplicate, 1);
    assert.equal(again.counts.unmatched, 1);
  });

  await t.test('resolve: link a credit to a recorded payment, or ignore with a reason', async () => {
    const post = (n, body, who = A) => api('POST', `/api/admin/reconciliation/imports/${first.impId}/lines/${n}/resolve`, { token: who.token, body });
    const paymentOf = async (reference) => (await db().collection('loan_payments').where('reference', '==', reference).get()).docs[0].data();
    expect(await post(4, { action: 'ignore', note: 'x' }), 400, 'VALIDATION_ERROR');
    expect(await post(1, { action: 'ignore', note: 'already matched?' }), 409, 'ALREADY_RESOLVED');
    expect(await post(4, { action: 'ignore', note: 'Not ours: refund requested' }, sup), 403, 'FORBIDDEN');
    expect(await post(6, { action: 'link', paymentId: (await paymentOf(refOk)).paymentId }), 422, 'ONLY_CREDITS_CAN_BE_LINKED');
    // line 2 is ₹250 but the payment is ₹200: cannot be linked, still open
    expect(await post(2, { action: 'link', paymentId: (await paymentOf(refMis)).paymentId }), 422, 'AMOUNT_MISMATCH');
    // a payment of another amount cannot be linked either
    expect(await post(4, { action: 'link', paymentId: (await paymentOf(refOk)).paymentId }), 422, 'AMOUNT_MISMATCH');
    expect(await post(2, { action: 'ignore', note: 'Customer paid ₹50 extra, refund sent' }), 200);
    expect(await post(6, { action: 'ignore', note: 'Bank charge, not ours' }), 200);
    const view = expect(await api('GET', `/api/admin/reconciliation/imports/${first.impId}`, { token: A.token }), 200);
    assert.deepEqual([view.import.counts.ignored, view.import.counts.amount_mismatch, view.import.counts.unmatched], [2, 0, 1]);
  });

  await t.test('rematch: after staff record the missing payment, the open line matches', async () => {
    await record(30_000, refLater);
    const out = expect(await api('POST', `/api/admin/reconciliation/imports/${first.impId}/rematch`, { token: A.token, body: {} }), 200);
    assert.equal(out.changed, 1);
    assert.deepEqual([out.counts.matched, out.counts.unmatched], [4, 0]);
    expect(await api('POST', `/api/admin/reconciliation/imports/${first.impId}/rematch`, { token: sup.token, body: {} }), 403, 'FORBIDDEN');
    assert.equal(expect(await api('POST', `/api/admin/reconciliation/imports/${first.impId}/rematch`, { token: A.token, body: {} }), 200).changed, 0);
    assert.ok((await db().collection('audit_events').where('type', '==', 'bank_statement_imported').get()).size >= 1);
  });

  await t.test('link: an unmatched credit is tied to a payment of the same amount', async () => {
    const reference = up();
    const p = await record(777_00, reference);
    const stray = expect(await upload(csv([`${d},NEFT NOREFERENCE,,,777.00,1`]), A, `?label=${encodeURIComponent(`${label} 2`)}`), 201);
    assert.equal(stray.counts.unmatched, 1);
    const linked = expect(await api('POST', `/api/admin/reconciliation/imports/${stray.impId}/lines/1/resolve`, { token: A.token, body: { action: 'link', paymentId: p.paymentId } }), 200);
    assert.equal(linked.status, 'linked');
    const again = expect(await upload(csv([`${d},NEFT OTHER,,,777.00,1`, `${d},NEFT ANOTHER,,,1.00,2`]), A, `?label=${encodeURIComponent(`${label} 3`)}`), 201);
    expect(await api('POST', `/api/admin/reconciliation/imports/${again.impId}/lines/1/resolve`, { token: A.token, body: { action: 'link', paymentId: p.paymentId } }), 409, 'PAYMENT_ALREADY_MATCHED');
  });
});
