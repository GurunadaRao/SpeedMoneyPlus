// Phase 11: the whole loan lifecycle end to end, with a leak sweep and a zero-server-error check.
// Priya Sharma borrows ₹50,000 for 6 months (30% total flat). Run via: npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq, idem, productBody } = require('../helpers/emu');
const L = require('../helpers/loans');
const { sign } = require('../../src/loans/gateway');

const NEEDLES = [L.AADHAAR, L.PAN, L.BANK.accountNumber];
const CONTACTS = ['9876501234', '9833333333']; // nominee + referrer numbers: encrypted at rest, masked on the wire
const ref = () => uniq('REF').toUpperCase().padEnd(12, 'X');

test('loan journey', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { expect, admin, customer, agent, db, config } = h;
  Object.assign(config, { devOtpBypass: true });
  Object.assign(config.policy, { otpResendCooldownSec: 0, otpMaxPerHour: 100000 });

  // every HTTP exchange is recorded: none may be a server error, and nothing except the audited PII endpoint may carry identifiers
  const traffic = [];
  const api = async (method, path, opts) => {
    const r = await h.api(method, path, opts);
    traffic.push({ method, path, status: r.status, text: r.text });
    return r;
  };

  const adm = await admin('admin', `jr-a-${uniq('x')}@loan-test.in`); // product owner, starts payout, records payments
  const confirmer = await admin('admin', `jr-b-${uniq('x')}@loan-test.in`);
  const verifier = await admin('admin', `jr-c-${uniq('x')}@loan-test.in`);
  const uw = await admin('underwriter');
  const priya = await customer(uniq('priya'), { phone: '+919876543210' });
  const suresh = await agent(uniq('suresh'));

  // ── 0. the product: ₹10,000–₹2,00,000, 6 months @ 30%, asset document from ₹50,000 ──
  const product = expect(await api('POST', '/api/admin/loan-products', { token: adm.token, headers: idem(), body: productBody({ title: 'Salary Advance', assetDocThresholdPaise: 5_000_000 }) }), 201);

  // ── 1. quote ──
  const q = expect(await api('POST', '/api/loans/quote', { token: priya.token, body: { productId: product.productId, principalPaise: 5_000_000, tenureMonths: 6, frequency: 'monthly' } }), 200);
  assert.equal(q.quote.interestPaise, 1_500_000);
  assert.equal(q.quote.totalPayablePaise, 6_500_000);
  assert.equal(q.quote.chargesPaise, 55_000);
  assert.equal(q.quote.netDisbursalPaise, 4_945_000);
  assert.deepEqual(q.quote.instalments, [1_083_334, 1_083_334, 1_083_333, 1_083_333, 1_083_333, 1_083_333]);

  // ── 2. referral (OTP-verified), then apply ──
  const { referralId } = expect(await api('POST', '/api/referrals/start', { token: priya.token, body: { name: 'Ravi Kumar', phone: '9833333333' } }), 201);
  expect(await api('POST', '/api/referrals/verify', { token: priya.token, body: { referralId, otp: '123456' } }), 200);
  const loan = expect(await api('POST', '/api/loans', { token: priya.token, headers: idem(), body: L.applyBody(product.productId, { principalPaise: 5_000_000, referralId }) }), 201);
  const loanId = loan.loanId;
  assert.equal(loan.status, 'UNDER_REVIEW');
  assert.equal(loan.assetDocRequired, true);
  assert.equal(loan.referral.phoneMasked, 'XXXXXX3333');

  // ── 3. KYC (with the asset document); the reviewer sends the Aadhaar photo back; Priya corrects it ──
  const kycBody = await L.kycBody(h, priya, loanId, { withAsset: true });
  const submitted = expect(await api('POST', `/api/loans/${loanId}/kyc`, { token: priya.token, body: kycBody }), 200);
  assert.equal(submitted.kyc.aadhaarMasked, `XXXX XXXX ${L.AADHAAR.slice(-4)}`);
  expect(await api('POST', `/api/admin/loans/${loanId}/return`, { token: uw.token, body: { fields: ['aadhaar'], reason: 'The Aadhaar image is blurry' } }), 200);
  const v = expect(await api('GET', `/api/loans/${loanId}`, { token: priya.token }), 200).version;
  const newAadhaar = await L.upload(h, priya, loanId, 'aadhaar', L.jpeg());
  expect(await api('POST', `/api/loans/${loanId}/resubmit`, { token: priya.token, body: { expectedVersion: v, documents: { aadhaar: { fileRef: newAadhaar } } } }), 200);

  // ── 4. approval, bank details, verification ──
  const approved = expect(await api('POST', `/api/admin/loans/${loanId}/approve`, { token: uw.token, body: {} }), 200);
  assert.equal(approved.loan.status, 'APPROVED');
  assert.equal((await db().doc(`users/${priya.uid}`).get()).data().accountStatus, 'active');
  expect(await api('POST', `/api/loans/${loanId}/bank`, { token: priya.token, body: L.BANK }), 200);
  expect(await api('POST', `/api/admin/loans/${loanId}/verify-bank`, { token: verifier.token, body: {} }), 200);

  // ── 5. key facts statement and OTP e-sign ──
  const shown = expect(await api('GET', `/api/loans/${loanId}/kfs`, { token: priya.token }), 200);
  assert.equal(shown.emiChoice.selected, null, 'first the customer chooses when EMIs start');
  const kfs = expect(await api('POST', `/api/loans/${loanId}/emi-start`, { token: priya.token, body: { start: 'this_month' } }), 200);
  assert.equal(kfs.kfs.repayment.emiPlan.start, 'this_month');
  assert.equal(kfs.kfs.quote.netDisbursalPaise, 4_945_000);
  assert.equal(kfs.kfs.borrower.name, 'Priya Sharma');
  const { proofId } = expect(await api('POST', `/api/loans/${loanId}/esign/start`, { token: priya.token, body: { kfsHash: kfs.kfsHash } }), 201);
  expect(await api('POST', `/api/loans/${loanId}/esign/verify`, { token: priya.token, body: { kfsHash: kfs.kfsHash, proofId, otp: '123456' } }), 200);

  // ── 6. disbursement by two other people ──
  expect(await api('POST', `/api/admin/loans/${loanId}/disbursement/start`, { token: adm.token, body: {} }), 200);
  const disbursed = expect(await api('POST', `/api/admin/loans/${loanId}/disbursement/confirm`, { token: confirmer.token, body: { utr: `HDFCR5${Date.now().toString().slice(-9)}`, amountPaise: 4_945_000 } }), 200);
  assert.equal(disbursed.loan.status, 'ACTIVE');
  assert.equal(disbursed.schedule.length, 6);
  assert.deepEqual(disbursed.schedule.map((i) => i.duePaise), q.quote.instalments);

  // ── 7. repayment: online (signed gateway callback), agent cash, office-recorded transfers ──
  const order = expect(await api('POST', `/api/loans/${loanId}/payments/order`, { token: priya.token, body: {} }), 201);
  assert.equal(order.amountPaise, 1_083_334);
  const body = JSON.stringify({ event: 'payment.captured', created_at: Math.floor(Date.now() / 1000), payload: { payment: { entity: { id: uniq('pay_').padEnd(20, 'j'), order_id: order.gatewayOrderId, amount: order.amountPaise, status: 'captured' } } } });
  const hook = await fetch(`${h.base}/api/payments/webhook`, { method: 'POST', headers: { 'Content-Type': 'application/json', 'x-razorpay-event-id': uniq('evt_'), 'x-razorpay-signature': sign(config.payments.webhookSecret, Buffer.from(body)) }, body });
  assert.equal(hook.status, 200);

  expect(await api('POST', `/api/admin/loans/${loanId}/assign-agent`, { token: adm.token, body: { agentId: suresh.uid } }), 200);
  const cash = expect(await api('POST', '/api/agent/payments/cash', { token: suresh.token, headers: idem(), body: { loanId, amountPaise: 1_083_334 } }), 201);
  assert.equal(cash.outstandingPaise, 6_500_000 - 2 * 1_083_334);
  const hov = expect(await api('POST', '/api/agent/handovers', { token: suresh.token, body: { amountPaise: 1_083_334 } }), 201);
  expect(await api('POST', `/api/admin/handovers/${hov.handoverId}/confirm`, { token: adm.token, body: {} }), 200);

  const partial = expect(await api('POST', `/api/admin/loans/${loanId}/payments`, { token: adm.token, body: { amountPaise: 500_000, channel: 'upi', reference: ref() } }), 201);
  assert.equal(partial.closed, false);
  const left = (await db().doc(`loans/${loanId}`).get()).data().summary.outstandingPaise;
  assert.equal(left, 6_500_000 - 2 * 1_083_334 - 500_000);
  const last = expect(await api('POST', `/api/admin/loans/${loanId}/payments`, { token: adm.token, body: { amountPaise: left, channel: 'bank_transfer', reference: ref() } }), 201);
  assert.equal(last.closed, true);

  // ── 8. closed, and the customer can borrow again ──
  const view = expect(await api('GET', `/api/loans/${loanId}`, { token: priya.token }), 200);
  assert.equal(view.status, 'CLOSED');
  assert.equal(view.summary.outstandingPaise, 0);
  const sched = expect(await api('GET', `/api/loans/${loanId}/schedule`, { token: priya.token }), 200);
  assert.ok(sched.installments.every((i) => i.status === 'paid' && i.paidPaise === i.duePaise));
  const payments = expect(await api('GET', `/api/loans/${loanId}/payments`, { token: priya.token }), 200).payments;
  assert.equal(payments.reduce((s, p) => s + p.amountPaise, 0), 6_500_000, 'every paisa accounted for');
  assert.deepEqual([...new Set(payments.map((p) => p.channel))].sort(), ['bank_transfer', 'cash', 'online', 'upi']);
  const events = expect(await api('GET', `/api/loans/${loanId}/timeline`, { token: priya.token }), 200).events.map((e) => e.type);
  for (const step of ['submitted', 'documents_submitted', 'returned', 'resubmitted', 'approved', 'bank_submitted', 'bank_verified', 'agreement_signed', 'disbursed', 'closed']) assert.ok(events.includes(step), `timeline has "${step}"`);
  expect(await api('POST', '/api/loans', { token: priya.token, headers: idem(), body: L.applyBody(product.productId) }), 201);

  // the office can still see the full identifiers — audited
  const pii = expect(await api('GET', `/api/admin/loans/${loanId}/pii`, { token: uw.token }), 200);
  assert.deepEqual(pii, { nomineePhone: '+919876501234', referralPhone: '+919833333333', aadhaarNumber: L.AADHAAR, panNumber: L.PAN, bankAccountNumber: L.BANK.accountNumber });

  // ── the sweeps ──
  await t.test('no request in the whole journey caused a server error', () => {
    const errors = traffic.filter((x) => x.status >= 500);
    assert.deepEqual(errors, [], errors.map((e) => `${e.method} ${e.path} → ${e.status}`).join('\n'));
    assert.ok(traffic.length >= 25, `the journey exercised ${traffic.length} calls`); // a guard against recording nothing
  });

  await t.test('no response except the audited PII endpoint ever carried a full identifier', () => {
    for (const x of traffic.filter((e) => !e.path.endsWith('/pii'))) L.assertNoLeak(x.text, [...NEEDLES, ...CONTACTS]);
  });

  await t.test('no document outside the encrypted PII store holds a full identifier', async () => {
    const scan = async (name, docs) => {
      // auth_proofs keeps the number an OTP was sent to for its short TTL (needed to resend); everything else must not.
      for (const d of docs) L.assertNoLeak(JSON.stringify(d.data()), name === 'auth_proofs' ? NEEDLES : [...NEEDLES, ...CONTACTS]);
      return `${name}:${docs.length}`;
    };
    const checked = [];
    for (const col of await db().listCollections()) {
      if (col.id === 'loan_pii') continue;
      checked.push(await scan(col.id, (await col.get()).docs));
    }
    for (const group of ['notifications', 'events', 'installments']) checked.push(await scan(group, (await db().collectionGroup(group).get()).docs));
    assert.ok(checked.length > 15, `scanned ${checked.length} collections`);
    const stored = (await db().doc(`loan_pii/${loanId}`).get()).data();
    L.assertNoLeak(stored, NEEDLES); // …and inside the PII store they are only ciphertext
    assert.match(stored.aadhaar, /^pii1:/);
  });

  await t.test('the audit trail tells the whole story without personal data', async () => {
    const mine = (await db().collection('audit_events').get()).docs.map((d) => d.data()).filter((a) => a.meta?.loanId === loanId);
    const types = new Set(mine.map((a) => a.type));
    for (const type of ['loan_submitted', 'kyc_submitted', 'loan_fields_returned', 'loan_fields_resubmitted', 'loan_approved', 'bank_submitted', 'bank_verified', 'esign_completed', 'disbursement_started', 'disbursement_confirmed', 'payment_recorded', 'pii_viewed']) {
      assert.ok(types.has(type), `audited: ${type}`);
    }
    L.assertNoLeak(mine, [...NEEDLES, '9876543210', '9833333333', '9876501234']);
  });
});
