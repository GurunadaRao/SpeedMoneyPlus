// Risk and fraud (I1–I7): duplicate detection, watchlist/AML block, bureau score, risk score, chargebacks. npm run test:emu
const crypto = require('node:crypto');
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq, idem } = require('../helpers/emu');
const L = require('../helpers/loans');
const { FakeBureau, setBureau } = require('../../src/risk/bureau');
const { fp } = require('../../src/risk/risk.service');

const PW = 'Field-Agent-Pass-9';
const letters = (n) => Array.from({ length: n }, () => String.fromCharCode(65 + crypto.randomInt(26))).join('');
const randomPan = () => `${letters(3)}${'ABCFGHJKLPT'[crypto.randomInt(11)]}${letters(1)}${String(crypto.randomInt(10000)).padStart(4, '0')}${letters(1)}`; // AAAT A9999 A

test('risk: duplicates, watchlist block, bureau, score, chargebacks', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, db, config, signIn } = h;
  Object.assign(config, { devOtpBypass: true });
  Object.assign(config.policy, { otpResendCooldownSec: 0, otpMaxPerHour: 100000 });
  const bureau = new FakeBureau();
  setBureau(bureau);
  const A = await admin('admin', `rk-a-${uniq('x')}@loan-test.in`);
  const B = await admin('admin', `rk-b-${uniq('x')}@loan-test.in`);
  const uw = await admin('underwriter');
  const sup = await admin('support');
  const product = await L.newProduct(h, A);

  // a loan under review with KYC submitted, with its own PAN
  const kycLoan = async (pan = randomPan()) => {
    const c = await customer(uniq('rk'));
    const loan = await L.applied(h, c, product.productId);
    await L.submittedKyc(h, c, loan.loanId, { panNumber: pan });
    return { c, loanId: loan.loanId, pan };
  };
  const risk = async (who, loanId) => api('GET', `/api/admin/loans/${loanId}/risk`, { token: who.token });

  await t.test('KYC submission records an assessment: duplicates across customers, no raw identifiers', async () => {
    const first = await kycLoan();
    const second = await kycLoan();
    const a = expect(await risk(uw, second.loanId), 200);
    assert.ok(a.signals.some((s) => s.code === 'duplicate_aadhaar'), 'the shared test Aadhaar is flagged');
    assert.ok(!a.signals.some((s) => s.code === 'duplicate_pan'), 'distinct PANs are not');
    assert.equal(a.trigger, 'kyc');
    L.assertNoLeak(a, [L.AADHAAR, first.pan, second.pan]);
    const again = expect(await api('POST', `/api/admin/loans/${second.loanId}/risk/run`, { token: uw.token, body: {} }), 200);
    assert.equal(again.trigger, 'manual');
    expect(await risk(sup, second.loanId), 403, 'FORBIDDEN');
    expect(await api('GET', `/api/admin/loans/ln_${'0'.repeat(24)}/risk`, { token: uw.token }), 404, 'NOT_FOUND');
    // the same PAN under a second customer is a duplicate_pan for both runs
    const dup = await kycLoan(first.pan);
    assert.ok(expect(await risk(uw, dup.loanId), 200).signals.some((s) => s.code === 'duplicate_pan'));
  });

  await t.test('bureau score feeds the risk score; an unreachable bureau is a soft signal', async () => {
    const pan = randomPan();
    bureau.setScore(pan, 450);
    const low = await kycLoan(pan);
    const a = expect(await risk(uw, low.loanId), 200);
    assert.deepEqual(a.bureau, { score: 450, source: 'fake' });
    assert.ok(a.signals.some((s) => s.code === 'bureau_very_low'));
    assert.ok(a.score >= 40);
    setBureau({ pull: async () => { throw new Error('down'); } });
    const down = await kycLoan();
    assert.ok(expect(await risk(uw, down.loanId), 200).signals.some((s) => s.code === 'bureau_unavailable'));
    setBureau(bureau);
  });

  await t.test('watchlist: staff rules; a blocking match stops approval until it is removed', async () => {
    const { c, loanId, pan } = await kycLoan();
    const body = { kind: 'pan', value: pan, action: 'block', reason: 'Sanctions list match' };
    expect(await api('POST', '/api/admin/watchlist', { token: uw.token, body }), 403, 'FORBIDDEN');
    expect(await api('POST', '/api/admin/watchlist', { token: A.token, body: { ...body, kind: 'ssn' } }), 400, 'VALIDATION_ERROR');
    const entry = expect(await api('POST', '/api/admin/watchlist', { token: A.token, body }), 201);
    assert.equal(entry.fp, fp('pan', pan));
    assert.equal(entry.tail, `…${pan.slice(-4)}`);
    assert.ok(!JSON.stringify(entry).includes(pan), 'only a fingerprint and the last four are kept');
    assert.ok(expect(await api('GET', '/api/admin/watchlist', { token: uw.token }), 200).entries.some((e) => e.fp === entry.fp));

    expect(await api('POST', `/api/admin/loans/${loanId}/approve`, { token: A.token, body: {} }), 422, 'RISK_BLOCKED');
    assert.equal(expect(await risk(uw, loanId), 200).block, true);
    expect(await api('POST', `/api/admin/watchlist/${entry.fp}/remove`, { token: A.token, body: { reason: 'x' } }), 400, 'VALIDATION_ERROR');
    expect(await api('POST', `/api/admin/watchlist/${entry.fp}/remove`, { token: A.token, body: { reason: 'Cleared after manual review' } }), 200);
    expect(await api('POST', `/api/admin/watchlist/${entry.fp}/remove`, { token: A.token, body: { reason: 'Cleared after manual review' } }), 404, 'NOT_FOUND');
    expect(await api('POST', `/api/admin/loans/${loanId}/approve`, { token: A.token, body: {} }), 200);
    void c;
  });

  await t.test('a review-only watchlist hit raises the score but does not block; AML name match ignores word order', async () => {
    const { loanId } = await kycLoan();
    const user = (await db().doc(`users/${(await db().doc(`loans/${loanId}`).get()).data().uid}`).get()).data();
    const name = `${user.firstName} ${user.lastName}`.trim();
    assert.ok(name.length > 2, 'the test customer has a name');
    const flipped = name.split(' ').reverse().join(' ');
    expect(await api('POST', '/api/admin/watchlist', { token: A.token, body: { kind: 'name', value: flipped, action: 'review', reason: 'Adverse media hit' } }), 201);
    const a = expect(await api('POST', `/api/admin/loans/${loanId}/risk/run`, { token: uw.token, body: {} }), 200);
    assert.ok(a.signals.some((s) => s.code === 'watchlist_review'));
    assert.equal(a.block, false);
    expect(await api('POST', `/api/admin/loans/${loanId}/approve`, { token: A.token, body: {} }), 200);
  });

  await t.test('chargebacks: the payment is reversed once, the dispute is tracked to an outcome', async () => {
    const email = `${uniq('rkag')}@agents.test`;
    const ag = expect(await api('POST', '/api/admin/agents', { token: A.token, body: { email, name: 'Suresh Kumar', phone: `98${String(crypto.randomInt(1e8)).padStart(8, '0')}`, password: PW } }), 201);
    const agentToken = await signIn(expect(await api('POST', '/api/agent/auth/login', { body: { email, password: PW } }), 200).customToken);
    const c = await customer(uniq('rkcb'));
    const loanId = await L.activeLoan(h, { starter: A, confirmer: B, verifier: A }, c, product.productId);
    expect(await api('POST', `/api/admin/loans/${loanId}/assign-agent`, { token: A.token, body: { agentId: ag.agentId } }), 200);
    const pay = expect(await api('POST', '/api/agent/payments/cash', { token: agentToken, headers: idem(), body: { loanId, amountPaise: 100000 } }), 201);
    const paymentId = pay.paymentId || pay.payment?.paymentId;
    assert.ok(paymentId, 'cash payment recorded');

    const body = { reason: 'Customer bank reported fraud', reference: 'DISPUTE-77231' };
    expect(await api('POST', `/api/admin/payments/${paymentId}/chargeback`, { token: uw.token, body }), 403, 'FORBIDDEN');
    expect(await api('POST', `/api/admin/payments/${paymentId}/chargeback`, { token: A.token, body: { reason: 'x' } }), 400, 'VALIDATION_ERROR');
    const cb = expect(await api('POST', `/api/admin/payments/${paymentId}/chargeback`, { token: A.token, body }), 201);
    assert.equal(cb.status, 'open');
    assert.equal((await db().doc(`loan_payments/${paymentId}`).get()).data().status, 'reversed');
    expect(await api('POST', `/api/admin/payments/${paymentId}/chargeback`, { token: A.token, body }), 409, 'CHARGEBACK_EXISTS');
    assert.ok(expect(await api('GET', '/api/admin/chargebacks?status=open', { token: A.token }), 200).chargebacks.some((x) => x.chargebackId === cb.chargebackId));
    expect(await api('POST', `/api/admin/chargebacks/${cb.chargebackId}/resolve`, { token: A.token, body: { outcome: 'maybe' } }), 400, 'VALIDATION_ERROR');
    assert.equal(expect(await api('POST', `/api/admin/chargebacks/${cb.chargebackId}/resolve`, { token: A.token, body: { outcome: 'lost', note: 'Bank sided with the customer' } }), 200).status, 'lost');
    expect(await api('POST', `/api/admin/chargebacks/${cb.chargebackId}/resolve`, { token: A.token, body: { outcome: 'won' } }), 409, 'ALREADY_RESOLVED');
  });
});
