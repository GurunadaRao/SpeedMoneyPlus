// Referral rewards (E8) and FAQ content (E14). Run via: npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq } = require('../helpers/emu');
const L = require('../helpers/loans');

const ref = () => uniq('REF').toUpperCase().padEnd(12, 'X');
const tenDigits = () => `9${String(Math.floor(Math.random() * 1e9)).padStart(9, '0')}`.slice(0, 10);

test('rewards and FAQ', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, db, config } = h;
  Object.assign(config, { devOtpBypass: true });
  Object.assign(config.policy, { otpResendCooldownSec: 0, otpMaxPerHour: 100000 });
  const ops = require('../../src/ops/ops.service');
  const rewards = require('../../src/loans/rewards.service');
  const sa = await admin('super_admin');
  const A = await admin('admin', `rw-a-${uniq('x')}@loan-test.in`);
  const B = await admin('admin', `rw-b-${uniq('x')}@loan-test.in`);
  const sup = await admin('support');
  const product = await L.newProduct(h, A);
  const setPolicy = async (body) => { expect(await api('PUT', '/api/admin/config/lending-policy', { token: sa.token, body: { ...body, reason: 'test setup change' } }), 200); ops.resetCache(); };

  // a customer who can earn rewards: their number is registered, so the referral resolves to them
  const referrer = async () => {
    const digits = tenDigits();
    const c = await customer(uniq('rf'), { phone: `+91${digits}` });
    await db().doc(`phone_index/+91${digits}`).set({ uid: c.uid });
    return { ...c, digits };
  };
  async function referredLoan(digits) {
    const c = await customer(uniq('rd'));
    const { referralId } = expect(await api('POST', '/api/referrals/start', { token: c.token, body: { name: 'Ravi Kumar', phone: digits } }), 201);
    expect(await api('POST', '/api/referrals/verify', { token: c.token, body: { referralId, otp: '123456' } }), 200);
    const loanId = await L.activeLoan(h, { starter: A, confirmer: B, verifier: A }, c, product.productId, { referralId });
    return { c, loanId, referralId };
  }
  const payInstalment = (loanId) => api('POST', `/api/admin/loans/${loanId}/payments`, { token: A.token, body: { amountPaise: 216_667, channel: 'bank_transfer', reference: ref() } }).then((r) => expect(r, 201));
  let shared;
  const mine = async (c) => expect(await api('GET', '/api/me/rewards', { token: c.token }), 200);

  await t.test('rewards are off by default; once on, a reward waits for the first paid instalment', async () => {
    const r1 = await referrer();
    const l1 = await referredLoan(r1.digits);
    assert.equal(await rewards.accrue(), 0, 'policy off');
    await setPolicy({ referralReward: { enabled: true, amountPaise: 15_000, minPaidInstalments: 1, maxPerReferrerPerMonth: 1 } });
    assert.equal((await db().doc(`referrals/${l1.referralId}`).get()).data().rewardState, 'open');
    await rewards.accrue();
    assert.equal((await db().doc(`referrals/${l1.referralId}`).get()).data().rewardState, 'open', 'no instalment paid yet: still waiting');
    assert.deepEqual((await mine(r1)).rewards, []);
    await payInstalment(l1.loanId);
    assert.ok((await rewards.accrue()) >= 1);
    const m = await mine(r1);
    assert.deepEqual([m.rewards.length, m.rewards[0].status, m.rewards[0].amountPaise, m.totals], [1, 'pending', 15_000, { pendingPaise: 15_000, paidPaise: 0 }]);
    assert.equal(m.rewards[0].rwdId, rewards.rwdIdFor(l1.referralId));
    const rewardNote = (await db().collection(`users/${r1.uid}/notifications`).where('type', '==', 'reward_earned').get()).size;
    assert.equal(rewardNote, 1);
    assert.equal(await rewards.accrue(), 0, 'a second run creates nothing');
    assert.equal((await db().collection('referral_rewards').where('referralId', '==', l1.referralId).get()).size, 1);
    assert.equal(JSON.stringify(m).includes(r1.digits), false);

    // the same referrer again in the same month: capped at one
    const l2 = await referredLoan(r1.digits);
    await payInstalment(l2.loanId);
    await rewards.accrue();
    const capped = (await db().doc(`referral_rewards/${rewards.rwdIdFor(l2.referralId)}`).get()).data();
    assert.equal(capped.status, 'capped');
    assert.equal((await mine(r1)).rewards.length, 1, 'a capped reward is not shown as owed');
    r1.reward = rewards.rwdIdFor(l1.referralId);
    shared = r1;
  });

  await t.test('a referrer without an account is recorded, not paid', async () => {
    const l = await referredLoan(tenDigits());
    await payInstalment(l.loanId);
    await rewards.accrue();
    const r = (await db().doc(`referral_rewards/${rewards.rwdIdFor(l.referralId)}`).get()).data();
    assert.deepEqual([r.status, r.referrerUid], ['no_account', null]);
    assert.ok(expect(await api('GET', '/api/admin/referral-rewards?status=no_account', { token: sup.token }), 200).rewards.some((x) => x.rwdId === r.rwdId));
  });

  await t.test('staff pay or reject; a payout reference is used once', async () => {
    const r1 = shared;
    const body = { action: 'pay', reference: ref() };
    expect(await api('POST', `/api/admin/referral-rewards/${r1.reward}/decide`, { token: sup.token, body }), 403, 'FORBIDDEN');
    expect(await api('POST', `/api/admin/referral-rewards/${r1.reward}/decide`, { token: A.token, body: { action: 'pay' } }), 400, 'VALIDATION_ERROR');
    expect(await api('POST', `/api/admin/referral-rewards/${r1.reward}/decide`, { token: A.token, body: { action: 'reject', reason: 'x' } }), 400, 'VALIDATION_ERROR');
    expect(await api('POST', `/api/admin/referral-rewards/rwd_${'0'.repeat(24)}/decide`, { token: A.token, body }), 404, 'NOT_FOUND');
    expect(await api('POST', `/api/admin/referral-rewards/${r1.reward}/decide`, { token: A.token, body }), 200);
    expect(await api('POST', `/api/admin/referral-rewards/${r1.reward}/decide`, { token: A.token, body: { action: 'pay', reference: ref() } }), 409, 'NOT_PENDING');
    assert.deepEqual((await mine(r1)).totals, { pendingPaise: 0, paidPaise: 15_000 });
    assert.equal((await db().collection(`users/${r1.uid}/notifications`).where('type', '==', 'reward_paid').get()).size, 1);

    const r2 = await referrer();
    const l = await referredLoan(r2.digits);
    await payInstalment(l.loanId);
    await rewards.accrue();
    const rid = rewards.rwdIdFor(l.referralId);
    expect(await api('POST', `/api/admin/referral-rewards/${rid}/decide`, { token: A.token, body }), 409, 'DUPLICATE_PAYOUT');
    expect(await api('POST', `/api/admin/referral-rewards/${rid}/decide`, { token: A.token, body: { action: 'reject', reason: 'Duplicate account suspected' } }), 200);
    assert.deepEqual((await mine(r2)).rewards, []);
    assert.equal(expect(await api('GET', '/api/admin/referral-rewards?status=rejected', { token: sup.token }), 200).rewards.some((x) => x.rwdId === rid), true);
  });

  await t.test('FAQ: starter set until staff publish; staff content in the customer language; search', async () => {
    const c = await customer(uniq('fq'));
    const faq = async (q = '') => expect(await api('GET', `/api/me/faq${q}`, { token: c.token }), 200);
    const starter = await faq();
    assert.ok(starter.items.length >= 5 && starter.items[0].faqId.startsWith('starter_') && starter.language === 'en');
    assert.ok((await faq('?lang=hi')).items[0].question.includes('ऋण'));
    assert.deepEqual((await faq('?q=complaint')).items.map((x) => x.category), ['account']);
    assert.equal((await faq('?category=payments')).items.length, 2);
    expect(await api('GET', '/api/me/faq?lang=xx', { token: c.token }), 400, 'VALIDATION_ERROR');

    const item = { category: 'loans', order: 1, question: { en: 'What is the interest rate?', hi: 'ब्याज दर क्या है?' }, answer: { en: 'It is a flat rate for the whole period.' } };
    expect(await api('POST', '/api/admin/faq', { token: sup.token, body: item }), 403, 'FORBIDDEN');
    expect(await api('POST', '/api/admin/faq', { token: A.token, body: { ...item, question: { hi: 'x' } } }), 400, 'VALIDATION_ERROR');
    const made = expect(await api('POST', '/api/admin/faq', { token: A.token, body: item }), 201);
    assert.equal(made.published, false);
    assert.equal((await faq()).items[0].faqId.startsWith('starter_'), true, 'a draft does not replace the starter set');
    expect(await api('POST', `/api/admin/faq/${made.faqId}/publish`, { token: A.token, body: { published: true } }), 200);
    const live = await faq();
    assert.deepEqual(live.items.map((x) => x.faqId), [made.faqId]);
    assert.equal((await faq('?lang=hi')).items[0].question, 'ब्याज दर क्या है?');
    assert.equal((await faq('?lang=hi')).items[0].answer, 'It is a flat rate for the whole period.', 'answer falls back to English');
    expect(await api('PUT', '/api/me/preferences', { token: c.token, body: { language: 'hi' } }), 200);
    assert.equal((await faq()).language, 'hi');
    const v2 = expect(await api('PUT', `/api/admin/faq/${made.faqId}`, { token: A.token, body: { ...item, order: 2 } }), 200);
    assert.deepEqual([v2.version, v2.order], [3, 2]);
    expect(await api('PUT', '/api/admin/faq/faq_000000000000000000000000', { token: A.token, body: item }), 404, 'NOT_FOUND');
    expect(await api('POST', `/api/admin/faq/${made.faqId}/publish`, { token: A.token, body: { published: false } }), 200);
    assert.equal((await faq()).items[0].faqId.startsWith('starter_'), true);
    assert.equal(expect(await api('GET', '/api/admin/faq', { token: sup.token }), 200).items.some((x) => x.faqId === made.faqId), true);
  });
});
