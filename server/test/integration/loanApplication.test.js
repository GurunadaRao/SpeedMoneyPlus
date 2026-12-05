// Phase 4: quote, apply (atomic, single open loan, frozen quote), referral OTP, cancel, reapply rules. Run via: npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq, idem, productBody } = require('../helpers/emu');

const applyBody = (productId, over = {}) => ({
  productId, principalPaise: 1_000_000, tenureMonths: 6, frequency: 'monthly',
  employmentType: 'salaried', monthlyIncomePaise: 4_200_000, employerName: 'Acme Textiles Pvt Ltd', employerAddress: '12 MG Road, Pune',
  nominee: { name: 'Rahul Sharma', phone: '9876501234', relationship: 'spouse' }, ...over,
});
const CUSTOMER_KEYS = ['assetDocRequired', 'checklist', 'createdAt', 'employment', 'loanId', 'nominee', 'product', 'quote', 'referral', 'returns', 'status', 'terms', 'updatedAt', 'version', 'kyc', 'bank'];

test('loan application', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const { api, expect, admin, customer, db, config } = await setup(t);
  Object.assign(config, { devOtpBypass: true }); // OTP is 123456, no SMS
  Object.assign(config.policy, { otpResendCooldownSec: 0, otpMaxPerHour: 100000 });
  const adm = await admin('admin');
  const product = expect(await api('POST', '/api/admin/loan-products', { token: adm.token, headers: idem(), body: productBody({ title: `App test ${uniq('p')}` }) }), 201);
  const apply = (c, body, headers = idem()) => api('POST', '/api/loans', { token: c.token, body, headers });

  await t.test('quote: matches the business tables, charges come off the payout, rules are enforced', async () => {
    const c = await customer(uniq('cq'));
    const q = (over) => api('POST', '/api/loans/quote', { token: c.token, body: { productId: product.productId, principalPaise: 1_000_000, tenureMonths: 6, frequency: 'monthly', ...over } });
    const ok = expect(await q({}), 200);
    assert.equal(ok.quote.interestPaise, 300_000); // ₹10,000 @ 30% total flat
    assert.equal(ok.quote.totalPayablePaise, 1_300_000);
    assert.equal(ok.quote.chargesPaise, 55_000); // platform ₹500 + service ₹50
    assert.equal(ok.quote.netDisbursalPaise, 945_000);
    assert.deepEqual(ok.quote.instalments, [216667, 216667, 216667, 216667, 216666, 216666]);
    assert.deepEqual(ok.quote.charges.map((x) => [x.code, x.amountPaise]), [['platform_charge', 50000], ['service_charge', 5000]]);
    assert.ok(ok.quote.aprPercent > 100, 'APR is computed on the net payout');
    const twelve = expect(await q({ principalPaise: 5_000_000, tenureMonths: 12 }), 200);
    assert.equal(twelve.quote.interestPaise, 1_800_000); // ₹50,000 @ 36%
    assert.equal(twelve.quote.instalments.length, 12);
    assert.equal(expect(await q({ frequency: 'biweekly' }), 200).quote.instalments.length, 12);
    expect(await q({ principalPaise: 500_000 }), 422, 'AMOUNT_OUT_OF_RANGE');
    expect(await q({ principalPaise: 30_000_000 }), 422, 'AMOUNT_OUT_OF_RANGE');
    expect(await q({ principalPaise: 1_200_000 }), 422, 'AMOUNT_NOT_ON_STEP');
    expect(await q({ tenureMonths: 9 }), 422, 'TENURE_NOT_OFFERED');
    for (const bad of [{ principalPaise: 1_000_000.5 }, { principalPaise: '1000000' }, { frequency: 'weekly' }, { tenureMonths: 0 }, { extra: 1 }]) expect(await q(bad), 400, 'VALIDATION_ERROR');
    expect(await q({ productId: `lp_${'0'.repeat(24)}` }), 404, 'PRODUCT_NOT_AVAILABLE');
    expect(await q({ productId: 'lp_nope' }), 400, 'VALIDATION_ERROR');
    expect(await api('POST', '/api/loans/quote', { body: {} }), 401);
  });

  await t.test('apply: eligibility and validation', async () => {
    const un = await customer(uniq('cu'), { onboardingCompletedAt: null });
    expect(await apply(un, applyBody(product.productId)), 403, 'ONBOARDING_INCOMPLETE');
    const ab = await customer(uniq('ca'), { accountStatus: 'abandoned' });
    expect(await apply(ab, applyBody(product.productId)), 403, 'ACCOUNT_NOT_ELIGIBLE');
    // Dates in India time, like the server's age rule (UTC is a day behind between 18:30 and 24:00 UTC).
    const yearsAgo = (y, days = 0) => new Date(Date.now() + 330 * 60_000 - days * 86_400_000).toISOString().slice(0, 10).replace(/^\d{4}/, (n) => String(Number(n) - y));
    expect(await apply(await customer(uniq('cy'), { dob: yearsAgo(21, -1) }), applyBody(product.productId)), 403, 'AGE_NOT_ELIGIBLE'); // 21 tomorrow
    expect(await apply(await customer(uniq('co'), { dob: yearsAgo(81) }), applyBody(product.productId)), 403, 'AGE_NOT_ELIGIBLE');
    expect(await apply(await customer(uniq('cn'), { dob: null }), applyBody(product.productId)), 403, 'AGE_NOT_ELIGIBLE');

    const c = await customer(uniq('cv'), { phone: '+919811111111' });
    expect(await apply(c, applyBody(product.productId), {}), 400, 'IDEMPOTENCY_KEY_REQUIRED');
    for (const over of [
      { principalPaise: 1_000_000.5 }, { status: 'APPROVED' }, { uid: 'someone_else' }, { checklist: { kycVerified: true } },
      { nominee: { name: 'Rahul Sharma', phone: '9876501234', relationship: 'cousin' } },
      { nominee: { name: 'Ra', phone: '9876501234', relationship: 'spouse' } },
      { nominee: { name: 'Rahul Sharma', phone: '12345', relationship: 'spouse' } },
      { nominee: { name: 'Rahul Sharma', phone: '9876501234', relationship: 'spouse', extra: 1 } },
      { employmentType: 'unemployed' }, { employerName: 'A' }, { employerAddress: 'x' }, { referralId: 'ref_bad' },
    ]) {
      assert.equal((await apply(c, applyBody(product.productId, over))).status, 400, JSON.stringify(over));
    }
    expect(await apply(c, applyBody(product.productId, { monthlyIncomePaise: 500_000 })), 422, 'INCOME_TOO_LOW');
    expect(await apply(c, applyBody(product.productId, { nominee: { name: 'Rahul Sharma', phone: '9811111111', relationship: 'spouse' } })), 422, 'INVALID_NOMINEE_PHONE');
    expect(await apply(c, applyBody(product.productId, { principalPaise: 1_200_000 })), 422, 'AMOUNT_NOT_ON_STEP');
    expect(await apply(c, applyBody(`lp_${'1'.repeat(24)}`)), 404, 'PRODUCT_NOT_AVAILABLE');
    assert.equal((await db().collection('loans').where('uid', '==', c.uid).get()).size, 0, 'no failed attempt leaves a loan behind');
    assert.equal((await db().doc(`lending_profiles/${c.uid}`).get()).exists, false, 'nor a lock');
  });

  let loan; let cust;
  await t.test('apply: creates one loan, locks the customer, freezes the quote, leaks nothing', async () => {
    cust = await customer(uniq('cl'));
    const H = idem();
    loan = expect(await apply(cust, applyBody(product.productId), H), 201);
    assert.match(loan.loanId, /^SML[0-9A-HJKMNP-TV-Z]{9}$/, 'loan number: 12 characters');
    assert.equal(loan.status, 'UNDER_REVIEW');
    assert.equal(loan.version, 1);
    assert.equal(loan.quote.netDisbursalPaise, 945_000);
    assert.deepEqual(loan.nominee, { name: 'Rahul Sharma', phoneMasked: 'XXXXXX1234', relationship: 'spouse' });
    const storedLoan = (await db().doc(`loans/${loan.loanId}`).get()).data();
    assert.ok(!JSON.stringify(storedLoan).includes('9876501234'), 'the nominee phone is stored only encrypted');
    assert.match(storedLoan.nominee.phoneToken, /^pii1:/);
    assert.equal(loan.referral, null);
    assert.deepEqual(loan.checklist, { documentsSubmitted: false, kycVerified: false, bankSubmitted: false, bankVerified: false, agreementSigned: false });
    assert.equal(loan.assetDocRequired, false);
    for (const k of Object.keys(loan)) assert.ok(CUSTOMER_KEYS.includes(k), `unexpected field ${k} in the customer view`);
    assert.ok(!('uid' in loan) && !('version' in loan.product), 'no internal identifiers');

    assert.equal((await db().doc(`lending_profiles/${cust.uid}`).get()).data().activeLoanId, loan.loanId);
    const audit = (await db().collection('audit_events').where('type', '==', 'loan_submitted').where('uid', '==', cust.uid).get()).docs[0].data();
    assert.ok(!JSON.stringify(audit).includes('9876501234'), 'audit trail holds no phone numbers');
    assert.equal((await db().collection('admin_inbox').where('requestId', '==', loan.loanId).get()).size, 1, 'admins are told');

    // same key + same body replays; different body is refused; a new key hits the single-loan rule
    assert.equal(expect(await apply(cust, applyBody(product.productId), H), 201).loanId, loan.loanId);
    expect(await apply(cust, applyBody(product.productId, { principalPaise: 1_500_000 }), H), 422, 'IDEMPOTENCY_KEY_REUSED');
    expect(await apply(cust, applyBody(product.productId)), 409, 'ACTIVE_LOAN_EXISTS');
    assert.equal((await db().collection('loans').where('uid', '==', cust.uid).get()).size, 1);
  });

  await t.test('apply: parallel submissions create exactly one loan', async () => {
    const c = await customer(uniq('cr'));
    const results = await Promise.all(Array.from({ length: 10 }, () => apply(c, applyBody(product.productId))));
    assert.equal(results.filter((r) => r.status === 201).length, 1, results.map((r) => r.text).join(' | '));
    for (const r of results.filter((x) => x.status !== 201)) {
      // 503 BUSY = transaction contention under load; refused, nothing created
      assert.ok([409, 503].includes(r.status), r.text);
      assert.equal(r.body.error.code, r.status === 409 ? 'ACTIVE_LOAN_EXISTS' : 'BUSY');
    }
    assert.equal((await db().collection('loans').where('uid', '==', c.uid).get()).size, 1);
  });

  await t.test('product edits never change a loan that is already in flight', async () => {
    const cur = expect(await api('GET', `/api/admin/loan-products/${product.productId}`, { token: adm.token }), 200);
    expect(await api('PUT', `/api/admin/loan-products/${product.productId}`, { token: adm.token, body: { ...productBody({ title: cur.title, tiers: [{ tenureMonths: 6, flatRateBps: 4500 }, { tenureMonths: 12, flatRateBps: 3600 }] }), expectedVersion: cur.version } }), 200);
    const fresh = expect(await api('GET', `/api/loans/${loan.loanId}`, { token: cust.token }), 200);
    assert.equal(fresh.terms.flatRateBps, 3000);
    assert.equal(fresh.quote.interestPaise, 300_000);
    const other = await customer(uniq('cn'));
    const q = expect(await api('POST', '/api/loans/quote', { token: other.token, body: { productId: product.productId, principalPaise: 1_000_000, tenureMonths: 6, frequency: 'monthly' } }), 200);
    assert.equal(q.quote.interestPaise, 450_000, 'new quotes use the new rate');
    const back = expect(await api('GET', `/api/admin/loan-products/${product.productId}`, { token: adm.token }), 200);
    expect(await api('PUT', `/api/admin/loan-products/${product.productId}`, { token: adm.token, body: { ...productBody({ title: back.title }), expectedVersion: back.version } }), 200);
  });

  await t.test('reading: owner only, 404 for everyone else, timeline, list', async () => {
    const stranger = await customer(uniq('cs'));
    expect(await api('GET', `/api/loans/${loan.loanId}`, { token: stranger.token }), 404, 'NOT_FOUND');
    expect(await api('GET', `/api/loans/${loan.loanId}/timeline`, { token: stranger.token }), 404, 'NOT_FOUND');
    expect(await api('POST', `/api/loans/${loan.loanId}/cancel`, { token: stranger.token }), 404, 'NOT_FOUND');
    for (const id of ['x', `ln_${'0'.repeat(24)}`, '..%2Fusers', `lp_${'a'.repeat(24)}`]) expect(await api('GET', `/api/loans/${id}`, { token: cust.token }), 404, 'NOT_FOUND');
    expect(await api('GET', `/api/loans/${loan.loanId}`), 401);
    expect(await api('GET', `/api/loans/${loan.loanId}`, { token: adm.token }), 403, 'FORBIDDEN');
    const { events } = expect(await api('GET', `/api/loans/${loan.loanId}/timeline`, { token: cust.token }), 200);
    assert.deepEqual(events.map((e) => e.type), ['submitted']);
    assert.deepEqual(Object.keys(events[0]).sort(), ['at', 'title', 'type']);
    const { loans } = expect(await api('GET', '/api/loans', { token: cust.token }), 200);
    assert.deepEqual(loans.map((l) => l.loanId), [loan.loanId]);
    assert.deepEqual(expect(await api('GET', '/api/loans', { token: stranger.token }), 200).loans, []);
  });

  await t.test('cancel: frees the lock without penalty, is idempotent, and a new application is allowed', async () => {
    const cancelled = await api('POST', `/api/loans/${loan.loanId}/cancel`, { token: cust.token });
    assert.equal(cancelled.status, 200, cancelled.text);
    assert.equal(cancelled.body.status, 'CANCELLED');
    assert.equal((await api('POST', `/api/loans/${loan.loanId}/cancel`, { token: cust.token })).body.status, 'CANCELLED');
    const lp = (await db().doc(`lending_profiles/${cust.uid}`).get()).data();
    assert.deepEqual([lp.activeLoanId, lp.rejectionCount, lp.cooldownUntil], [null, 0, null]);
    const stored = (await db().doc(`loans/${loan.loanId}`).get()).data();
    assert.ok(stored.piiPurgeAt === null && stored.piiPurged === false, 'kept permanently: no retention clock (decision D-D)');
    const again = expect(await apply(cust, applyBody(product.productId)), 201);
    assert.notEqual(again.loanId, loan.loanId);
    // a signed agreement can no longer be cancelled by the customer
    await db().doc(`loans/${again.loanId}`).update({ 'checklist.agreementSigned': true });
    expect(await api('POST', `/api/loans/${again.loanId}/cancel`, { token: cust.token }), 409, 'CANNOT_CANCEL');
  });

  await t.test('reapply: cool-down after a rejection and a lifetime cap', async () => {
    const c = await customer(uniq('cd'));
    const future = new Date(Date.now() + 5 * 864e5);
    await db().doc(`lending_profiles/${c.uid}`).set({ uid: c.uid, activeLoanId: null, rejectionCount: 1, cooldownUntil: future, version: 1 });
    const r = await apply(c, applyBody(product.productId));
    assert.equal(r.status, 403);
    assert.equal(r.body.error.code, 'REAPPLY_COOLDOWN');
    assert.equal(new Date(r.body.error.cooldownUntil).getTime(), future.getTime());
    await db().doc(`lending_profiles/${c.uid}`).update({ rejectionCount: 3, cooldownUntil: new Date(Date.now() - 1000) });
    expect(await apply(c, applyBody(product.productId)), 403, 'REAPPLY_LIMIT');
    await db().doc(`lending_profiles/${c.uid}`).update({ rejectionCount: 2 });
    expect(await apply(c, applyBody(product.productId)), 201);
  });

  await t.test('referral: OTP-verified before submit, single use, bound to its owner and to distinct phones', async () => {
    const c = await customer(uniq('cf'), { phone: '+919822222222' });
    const R = (path, body, who = c) => api('POST', `/api/referrals/${path}`, { token: who.token, body });
    expect(await R('start', { name: 'Ravi Kumar', phone: '9822222222' }), 422, 'INVALID_REFERRAL_PHONE'); // own number
    expect(await R('start', { name: 'Ravi Kumar', phone: '12345' }), 400, 'VALIDATION_ERROR');
    expect(await R('start', { phone: '9833333333' }), 400, 'VALIDATION_ERROR'); // the referrer's name is required
    expect(await R('start', { name: '<b>x</b>', phone: '9833333333' }), 400, 'VALIDATION_ERROR');
    expect(await R('start', { name: 'Ravi Kumar', phone: '9833333333', extra: 1 }), 400, 'VALIDATION_ERROR');
    const { referralId } = expect(await R('start', { name: 'Ravi Kumar', phone: '9833333333' }), 201);
    assert.match(referralId, /^ref_[a-f0-9]{24}$/);
    const doc = (await db().doc(`referrals/${referralId}`).get()).data();
    assert.equal(doc.status, 'pending');
    assert.equal(doc.name, 'Ravi Kumar', 'referrer name stored');
    assert.ok(doc.expireAt, 'unattached referrals expire');

    expect(await apply(c, applyBody(product.productId, { referralId })), 422, 'REFERRAL_NOT_VERIFIED'); // not verified yet
    expect(await R('verify', { referralId, otp: '000000' }), 400, 'OTP_INVALID');
    const stranger = await customer(uniq('cx'));
    expect(await R('verify', { referralId, otp: '123456' }, stranger), 404, 'NOT_FOUND');
    expect(await apply(stranger, applyBody(product.productId, { referralId })), 404, 'NOT_FOUND');
    expect(await R('verify', { referralId, otp: '123456' }), 200);
    expect(await R('verify', { referralId, otp: '123456' }), 200); // idempotent
    const verified = (await db().doc(`referrals/${referralId}`).get()).data();
    assert.ok(verified.verifiedAt && verified.proofHash && verified.status === 'verified');
    assert.ok(!JSON.stringify((await db().collection('audit_events').where('type', '==', 'referral_verified').get()).docs.map((d) => d.data())).includes('9833333333'));

    expect(await apply(c, applyBody(product.productId, { referralId, nominee: { name: 'Rahul Sharma', phone: '9833333333', relationship: 'friend' } })), 422, 'INVALID_REFERRAL_PHONE');
    const okLoan = expect(await apply(c, applyBody(product.productId, { referralId })), 201);
    assert.equal(okLoan.referral.phoneMasked, 'XXXXXX3333');
    assert.equal(okLoan.referral.name, 'Ravi Kumar', 'referrer name on the loan');
    assert.ok(!('phone' in okLoan.referral) && !('phoneToken' in okLoan.nominee));
    for (const path of [`loans/${okLoan.loanId}`, `referrals/${referralId}`]) {
      assert.ok(!JSON.stringify((await db().doc(path).get()).data()).includes('9833333333'), `${path}: referrer phone stored only encrypted`);
    }
    const attached = (await db().doc(`referrals/${referralId}`).get()).data();
    assert.deepEqual([attached.status, attached.referredLoanId, attached.expireAt], ['attached', okLoan.loanId, null]);
    expect(await R('verify', { referralId, otp: '123456' }), 409, 'REFERRAL_ALREADY_USED');
    // after cancelling, the same referral cannot be reused on a new loan
    expect(await api('POST', `/api/loans/${okLoan.loanId}/cancel`, { token: c.token }), 200);
    expect(await apply(c, applyBody(product.productId, { referralId })), 422, 'REFERRAL_NOT_VERIFIED');
  });

  await t.test('referral is mandatory when the policy is on (the default outside tests)', async () => {
    const c = await customer(uniq('cr'));
    config.policy.referralRequired = true;
    try {
      expect(await apply(c, applyBody(product.productId)), 422, 'REFERRAL_REQUIRED');
    } finally {
      config.policy.referralRequired = false;
    }
  });

  await t.test('referral: a stale verification expires, resend and daily caps hold', async () => {
    const c = await customer(uniq('cg'), { phone: '+919844444444' });
    const R = (path, body) => api('POST', `/api/referrals/${path}`, { token: c.token, body });
    const { referralId } = expect(await R('start', { name: 'Ravi Kumar', phone: '9855555555' }), 201);
    expect(await R('verify', { referralId, otp: '123456' }), 200);
    await db().doc(`referrals/${referralId}`).update({ verifiedAt: new Date(Date.now() - 2 * 3600e3) });
    expect(await apply(c, applyBody(product.productId, { referralId })), 422, 'REFERRAL_NOT_VERIFIED');
    expect(await R('resend', { referralId }), 409, 'REFERRAL_NOT_PENDING');

    const second = expect(await R('start', { name: 'Ravi Kumar', phone: '9866666666' }), 201).referralId;
    for (let i = 0; i < config.policy.referralMaxResends; i++) expect(await R('resend', { referralId: second }), 200);
    expect(await R('resend', { referralId: second }), 429, 'REFERRAL_RESEND_LIMIT');
    // 2 started so far; the per-customer daily cap is 5
    for (let i = 0; i < config.policy.referralStartsPerDay - 2; i++) expect(await R('start', { name: 'Ravi Kumar', phone: `98777777${String(10 + i)}` }), 201);
    expect(await R('start', { name: 'Ravi Kumar', phone: '9888888888' }), 429, 'REFERRAL_LIMIT');
  });
});
