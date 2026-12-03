// Accounting reports from a real ledger: snapshot, classification, trial balance, P&L, balance sheet, investor report, exports.
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq, idem } = require('../helpers/emu');
const L = require('../helpers/loans');
const { istDate } = require('../../src/loans/common');

const PW = 'Field-Agent-Pass-9';
const phone = () => `98${String(Math.floor(Math.random() * 1e8)).padStart(8, '0')}`;

test('accounting: snapshot, classification and reports', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, db, config, signIn } = h;
  Object.assign(config, { devOtpBypass: true });
  Object.assign(config.policy, { otpResendCooldownSec: 0, otpMaxPerHour: 100000 });
  const A = await admin('admin', `ac-a-${uniq('x')}@loan-test.in`);
  const B = await admin('admin', `ac-b-${uniq('x')}@loan-test.in`);
  const uw = await admin('underwriter');
  const sup = await admin('support');
  const product = await L.newProduct(h, A);

  const email = `${uniq('acag')}@agents.test`;
  const ag = expect(await api('POST', '/api/admin/agents', { token: A.token, body: { email, name: 'Suresh Kumar', phone: phone(), password: PW } }), 201);
  const agentToken = await signIn(expect(await api('POST', '/api/agent/auth/login', { body: { email, password: PW } }), 200).customToken);
  const loanFor = async () => {
    const c = await customer(uniq('ac'));
    const loanId = await L.activeLoan(h, { starter: A, confirmer: B, verifier: A }, c, product.productId);
    expect(await api('POST', `/api/admin/loans/${loanId}/assign-agent`, { token: A.token, body: { agentId: ag.agentId } }), 200);
    return loanId;
  };
  const current = await loanFor();
  const late = await loanFor();
  expect(await api('POST', '/api/agent/payments/cash', { token: agentToken, headers: idem(), body: { loanId: current, amountPaise: 216667 } }), 201);
  // make the second loan's first instalment 20 days overdue
  await db().doc(`loan_schedules/${late}/installments/1`).update({ dueDate: istDate(new Date(Date.now() - 20 * 86400e3)) });
  const today = istDate();

  await t.test('permissions: only accounting staff run snapshots and read the books', async () => {
    for (const who of [uw, sup]) {
      expect(await api('POST', '/api/admin/accounting/snapshots', { token: who.token, body: {} }), 403, 'FORBIDDEN');
      expect(await api('GET', '/api/admin/accounting/trial-balance', { token: who.token }), 403, 'FORBIDDEN');
    }
    assert.ok(expect(await api('GET', '/api/admin/accounting/chart', { token: A.token }), 200).accounts.length >= 10);
    expect(await api('POST', '/api/admin/accounting/snapshots', { token: A.token, body: { date: 'tomorrow' } }), 400, 'VALIDATION_ERROR');
    expect(await api('GET', '/api/admin/accounting/trial-balance?date=2001-01-01', { token: A.token }), 404, 'NO_SNAPSHOT');
  });

  await t.test('snapshot: classifies each loan; the trial balance balances; the balance sheet agrees', async () => {
    const out = expect(await api('POST', '/api/admin/accounting/snapshots', { token: A.token, body: {} }), 201);
    assert.equal(out.date, today);
    const ok = (await db().doc(`loan_classification/${current}`).get()).data();
    assert.deepEqual([ok.bucket, ok.dpd, ok.npa], ['standard', 0, false]);
    assert.ok(ok.principalOutstandingPaise > 0 && ok.principalOutstandingPaise < ok.disbursedPaise, 'a payment reduced the principal');
    const od = (await db().doc(`loan_classification/${late}`).get()).data();
    assert.deepEqual([od.bucket, od.dpd], ['sma0', 20]);
    assert.ok(od.provisionPaise > 0);

    const tb = expect(await api('GET', `/api/admin/accounting/trial-balance?date=${today}`, { token: A.token }), 200);
    assert.equal(tb.totalDebitPaise, tb.totalCreditPaise);
    assert.ok(tb.lines.find((l) => l.code === '1200').debitPaise > 0);
    const bs = expect(await api('GET', `/api/admin/accounting/balance-sheet?date=${today}`, { token: A.token }), 200);
    assert.equal(bs.totalAssetsPaise, bs.totalLiabilitiesAndEquityPaise);
    assert.equal(expect(await api('POST', '/api/admin/accounting/snapshots', { token: A.token, body: { date: today } }), 201).date, today, 're-running overwrites the day');
  });

  await t.test('P&L, investor report and regulatory exports', async () => {
    const pnl = expect(await api('GET', `/api/admin/accounting/pnl?from=${today}&to=${today}`, { token: A.token }), 200);
    assert.equal(pnl.netProfitPaise, pnl.totalIncomePaise - pnl.totalExpensesPaise);
    assert.ok(pnl.income.find((l) => l.code === '4200').amountPaise > 0, 'disbursal fees are income');
    expect(await api('GET', `/api/admin/accounting/pnl?from=${today}&to=2001-01-01`, { token: A.token }), 400, 'VALIDATION_ERROR');

    const inv = expect(await api('GET', `/api/admin/accounting/investor-report?date=${today}`, { token: A.token }), 200);
    assert.ok(inv.aumPaise > 0 && inv.activeLoans >= 2);
    assert.ok(inv.collectionEfficiencyBps >= 0 && inv.collectionEfficiencyBps <= 10000);
    assert.ok(inv.buckets.sma0.loans >= 1);

    const raw = await api('GET', '/api/admin/accounting/exports/loan-book', { token: A.token });
    assert.equal(raw.status, 200);
    const csv = typeof raw.body === 'string' ? raw.body : raw.text ?? JSON.stringify(raw.body);
    assert.ok(csv.includes(current) && csv.includes(late), 'the loan book lists both loans');
    expect(await api('GET', '/api/admin/accounting/exports/npa-register', { token: sup.token }), 403, 'FORBIDDEN');
    assert.equal((await api('GET', '/api/admin/accounting/exports/npa-register', { token: A.token })).status, 200);
  });
});
