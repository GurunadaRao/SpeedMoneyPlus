// Phase 7: bank details + verification, KFS, OTP e-sign. Run via: npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq, idem } = require('../helpers/emu');
const L = require('../helpers/loans');

test('loan bank & e-sign', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, db, config } = h;
  Object.assign(config, { devOtpBypass: true });
  Object.assign(config.policy, { otpResendCooldownSec: 0, otpMaxPerHour: 100000 });
  const adm = await admin('admin');
  const uw = await admin('underwriter');
  const sup = await admin('support');
  const product = await L.newProduct(h, adm);

  const bank = (c, loanId, body = L.BANK, headers) => api('POST', `/api/loans/${loanId}/bank`, { token: c.token, body, headers });
  const verifyBank = (loanId, who = uw) => api('POST', `/api/admin/loans/${loanId}/verify-bank`, { token: who.token, body: {} });
  const kfs = (c, loanId) => api('GET', `/api/loans/${loanId}/kfs`, { token: c.token });
  const emiStart = (c, loanId, start = 'next_month') => api('POST', `/api/loans/${loanId}/emi-start`, { token: c.token, body: { start } });
  const mine = async (c, loanId) => expect(await api('GET', `/api/loans/${loanId}`, { token: c.token }), 200);
  const approved = async (over) => { const c = await customer(uniq('ag'), over); return { c, loanId: await L.approvedLoan(h, adm, c, product.productId) }; };

  await t.test('bank: only after approval, validated, stored encrypted, masked everywhere else', async () => {
    const c = await customer(uniq('bk')); const early = await L.applied(h, c, product.productId);
    expect(await bank(c, early.loanId), 409, 'NOT_AT_BANK_STAGE'); // not approved yet

    const { c: cust, loanId } = await approved();
    for (const body of [{ ...L.BANK, ifsc: 'HDFC1001234' }, { ...L.BANK, ifsc: 'hdfc001234' }, { ...L.BANK, accountNumber: '12345678' }, { ...L.BANK, accountNumber: '1234 5678 9012' },
      { ...L.BANK, accountNumber: 'ABCDEFGHIJK' }, { ...L.BANK, accountHolderName: 'X' }, { ...L.BANK, extra: 1 }, { accountNumber: L.BANK.accountNumber, ifsc: L.BANK.ifsc }]) {
      assert.equal((await bank(cust, loanId, body)).status, 400, JSON.stringify(body));
    }
    const H = idem();
    const out = expect(await bank(cust, loanId, L.BANK, H), 200);
    assert.deepEqual(out.bank, { holderName: 'Priya Sharma', ifsc: 'HDFC0001234', accountMasked: 'XXXXXXXXXX6789' });
    assert.equal(out.checklist.bankSubmitted, true);
    L.assertNoLeak(out);

    L.assertNoLeak((await db().doc(`loans/${loanId}`).get()).data().bank, [L.BANK.accountNumber]);
    const pii = (await db().doc(`loan_pii/${loanId}`).get()).data();
    assert.match(pii.bankAccount, /^pii1:1:/);
    L.assertNoLeak(pii);
    L.assertNoLeak((await db().collection('audit_events').get()).docs.map((d) => d.data()));
    L.assertNoLeak((await db().collection(`loan_timeline/${loanId}/events`).get()).docs.map((d) => d.data()));

    assert.equal(expect(await bank(cust, loanId, L.BANK, H), 200).bank.accountMasked, 'XXXXXXXXXX6789', 'replay');
    expect(await bank(cust, loanId, { ...L.BANK, accountNumber: '50100999999999' }), 409, 'ALREADY_SUBMITTED');
    const stranger = await customer(uniq('bx'));
    expect(await bank(stranger, loanId), 404, 'NOT_FOUND');

    const detail = expect(await api('GET', `/api/admin/loans/${loanId}`, { token: sup.token }), 200);
    assert.equal(detail.loan.bank.nameMatches, true);
    assert.equal(detail.applicant.dob, undefined, 'support (no pii.read) never sees the date of birth');
    assert.match(detail.applicant.phone, /^XXXXXX\d{4}$/, 'support sees a masked phone');
    assert.ok(!('line1' in (detail.applicant.address ?? {})), 'and no street address');
    const full = expect(await api('GET', `/api/admin/loans/${loanId}`, { token: uw.token }), 200);
    assert.deepEqual([full.applicant.firstName, full.applicant.lastName, full.applicant.dob], ['Priya', 'Sharma', '1992-04-12'], 'biodata is read from the onboarding profile (pii.read roles)');
    L.assertNoLeak(detail);
    const pv = expect(await api('GET', `/api/admin/loans/${loanId}/pii`, { token: uw.token }), 200);
    assert.equal(pv.bankAccountNumber, L.BANK.accountNumber);
    const viewed = (await db().collection('audit_events').where('type', '==', 'pii_viewed').where('uid', '==', uw.adminId).get()).docs.map((d) => d.data());
    assert.ok(viewed.some((a) => a.meta.loanId === loanId && a.meta.fields.includes('bankAccount')), 'the bank account view is audited');
  });

  await t.test('bank: a holder name that does not match the customer is flagged for the reviewer', async () => {
    const { c, loanId } = await approved();
    expect(await bank(c, loanId, { ...L.BANK, accountHolderName: 'Rohit Verma' }), 200);
    assert.equal(expect(await api('GET', `/api/admin/loans/${loanId}`, { token: uw.token }), 200).loan.bank.nameMatches, false);
    assert.ok(!('nameMatches' in (await mine(c, loanId)).bank), 'the customer view does not carry the flag');
  });

  await t.test('verify-bank: permission, order, no open returns, once', async () => {
    const { c, loanId } = await approved();
    expect(await verifyBank(loanId), 409, 'BANK_NOT_SUBMITTED');
    expect(await bank(c, loanId), 200);
    expect(await verifyBank(loanId, sup), 403, 'FORBIDDEN');
    expect(await api('POST', `/api/admin/loans/${loanId}/verify-bank`, { token: c.token, body: {} }), 403, 'FORBIDDEN');
    expect(await api('POST', `/api/admin/loans/${loanId}/verify-bank`, { body: {} }), 401);
    expect(await api('POST', `/api/admin/loans/${loanId}/return`, { token: uw.token, body: { fields: ['nominee'], reason: 'Please recheck the nominee' } }), 200);
    expect(await verifyBank(loanId), 409, 'OPEN_RETURNS');
    expect(await api('POST', `/api/admin/loans/${loanId}/clear-return`, { token: uw.token, body: { fields: ['nominee'] } }), 200);
    const ok = expect(await verifyBank(loanId), 200);
    assert.equal(ok.loan.checklist.bankVerified, true);
    assert.equal(ok.loan.review.bankVerifiedBy, uw.adminId);
    expect(await verifyBank(loanId), 409, 'ALREADY_VERIFIED');
    assert.equal((await db().collection(`users/${c.uid}/notifications`).where('type', '==', 'bank_verified').get()).size, 1);
  });

  await t.test('bank: returned details are corrected through resubmit, not a second submission', async () => {
    const { c, loanId } = await approved();
    expect(await bank(c, loanId), 200);
    expect(await api('POST', `/api/admin/loans/${loanId}/return`, { token: uw.token, body: { fields: ['bank'], reason: 'IFSC does not match the bank' } }), 200);
    const view = await mine(c, loanId);
    assert.equal(view.checklist.bankSubmitted, false);
    expect(await bank(c, loanId, { ...L.BANK, ifsc: 'ICIC0000001' }), 409, 'USE_RESUBMIT');
    expect(await verifyBank(loanId), 409, 'BANK_NOT_SUBMITTED');
    const fixed = expect(await api('POST', `/api/loans/${loanId}/resubmit`, { token: c.token, body: { expectedVersion: view.version, bank: { ...L.BANK, ifsc: 'ICIC0000001', accountNumber: '60200987654321' } } }), 200);
    assert.deepEqual(fixed.bank, { holderName: 'Priya Sharma', ifsc: 'ICIC0000001', accountMasked: 'XXXXXXXXXX4321' });
    assert.equal(fixed.checklist.bankSubmitted, true);
    L.assertNoLeak(fixed, ['60200987654321', L.BANK.accountNumber]);
    assert.equal(expect(await api('GET', `/api/admin/loans/${loanId}/pii`, { token: uw.token }), 200).bankAccountNumber, '60200987654321');
    expect(await verifyBank(loanId), 200);
    expect(await api('POST', `/api/admin/loans/${loanId}/return`, { token: uw.token, body: { fields: ['bank'], reason: 'Changed my mind' } }), 409, 'FIELD_NOT_RETURNABLE'); // verified bank details are final
  });

  await t.test('KFS: only when ready; built from the loan; stable hash; nothing sensitive', async () => {
    const { c, loanId } = await approved();
    expect(await kfs(c, loanId), 409, 'KFS_NOT_READY'); // bank not verified
    expect(await bank(c, loanId), 200);
    expect(await kfs(c, loanId), 409, 'KFS_NOT_READY');
    expect(await verifyBank(loanId), 200);
    expect(await emiStart(c, loanId), 200);
    const k = expect(await kfs(c, loanId), 200);
    assert.match(k.kfsHash, /^[a-f0-9]{64}$/);
    assert.equal(k.signed, false);
    assert.deepEqual(Object.keys(k.kfs).sort(), ['bank', 'borrower', 'loanId', 'nominee', 'officer', 'policy', 'product', 'quote', 'referral', 'repayment', 'sanctionedOn', 'terms']);
    assert.match(k.kfs.sanctionedOn, /^\d{4}-\d{2}-\d{2}$/, 'sanction date = the approval date');
    assert.deepEqual(Object.keys(k.kfs.policy).sort(), ['bounceFeePaise', 'coolingOff', 'foreclosure', 'lateFee'], 'the charges the letter discloses are part of what is signed');
    // the sanction letter as the customer reads it before signing (the same blocks are printed in the PDF)
    const words = JSON.stringify(k.sanction);
    for (const s of ['Key Facts Statement', 'SANCTION LETTER', loanId, 'Priya Sharma', 'COMPUTATION OF APR']) assert.ok(words.includes(s), `sanction shows ${s}`);
    assert.deepEqual(k.sanction.filter((b) => b.t === 'accept').map((b) => b.evidence), [null, null], 'not accepted yet');
    assert.equal(k.kfs.borrower.name, 'Priya Sharma');
    assert.equal(k.kfs.quote.netDisbursalPaise, 945_000);
    assert.equal(k.kfs.quote.chargesPaise, 55_000);
    assert.equal(k.kfs.quote.totalPayablePaise, 1_300_000);
    assert.ok(k.kfs.quote.aprPercent > 100);
    assert.equal(k.kfs.repayment.instalmentCount, 6);
    assert.deepEqual(k.kfs.bank, { holderName: 'Priya Sharma', ifsc: 'HDFC0001234', accountMasked: 'XXXXXXXXXX6789' });
    L.assertNoLeak(k);
    assert.ok(!JSON.stringify(k).includes(c.uid), 'no internal ids');
    assert.equal(expect(await kfs(c, loanId), 200).kfsHash, k.kfsHash, 'same loan, same hash');
    const stranger = await customer(uniq('kf'));
    expect(await kfs(stranger, loanId), 404, 'NOT_FOUND');
    expect(await api('GET', `/api/loans/${loanId}/kfs`), 401);

    // changing what the customer agrees to changes the hash: a nominee correction after the KFS was shown
    expect(await api('POST', `/api/admin/loans/${loanId}/return`, { token: uw.token, body: { fields: ['nominee'], reason: 'Please re-enter the nominee' } }), 200);
    const v = (await mine(c, loanId)).version;
    expect(await api('POST', `/api/loans/${loanId}/resubmit`, { token: c.token, body: { expectedVersion: v, nominee: { name: 'Meena Sharma', phone: '9700000009', relationship: 'parent' } } }), 200);
    const k2 = expect(await kfs(c, loanId), 200);
    assert.notEqual(k2.kfsHash, k.kfsHash);
    expect(await api('POST', `/api/loans/${loanId}/esign/start`, { token: c.token, body: { kfsHash: k.kfsHash } }), 409, 'KFS_CHANGED'); // they saw the old one
  });

  await t.test('e-sign: OTP + the exact document hash; single use; then everything is frozen', async () => {
    const { c, loanId } = await approved();
    expect(await bank(c, loanId), 200);
    expect(await verifyBank(loanId), 200);
    const { kfsHash } = expect(await emiStart(c, loanId), 200);
    const start = (body, who = c, id = loanId) => api('POST', `/api/loans/${id}/esign/start`, { token: who.token, body });
    const verify = (body, who = c, id = loanId) => api('POST', `/api/loans/${id}/esign/verify`, { token: who.token, body });

    expect(await start({ kfsHash: 'f'.repeat(64) }), 409, 'KFS_CHANGED');
    for (const bad of [{}, { kfsHash: 'nope' }, { kfsHash, extra: 1 }]) expect(await start(bad), 400, 'VALIDATION_ERROR');
    expect(await start({ kfsHash }, await customer(uniq('es'))), 404, 'NOT_FOUND');
    const { proofId } = expect(await start({ kfsHash }), 201);
    assert.match(proofId, /^prf_[a-f0-9]{32}$/);

    expect(await verify({ kfsHash, proofId, otp: '000000' }), 400, 'OTP_INVALID');
    expect(await verify({ kfsHash: 'f'.repeat(64), proofId, otp: '123456' }), 409, 'KFS_CHANGED');
    expect(await verify({ kfsHash, proofId: 'prf_nope', otp: '123456' }), 400, 'VALIDATION_ERROR');
    expect(await verify({ kfsHash, proofId, otp: '123456' }, await customer(uniq('eo'))), 404, 'NOT_FOUND');
    assert.equal((await mine(c, loanId)).checklist.agreementSigned, false, 'failed attempts sign nothing');

    const ok = expect(await verify({ kfsHash, proofId, otp: '123456' }), 200);
    assert.equal(ok.signed, true);
    assert.equal(expect(await verify({ kfsHash, proofId, otp: '123456' }), 200).signedAt, ok.signedAt, 'idempotent');
    assert.equal((await mine(c, loanId)).checklist.agreementSigned, true);

    const ag = (await db().doc(`loan_agreements/${loanId}`).get()).data();
    assert.ok(ag.signedAt && ag.kfsHash === kfsHash && ag.otpProofHash.length === 64);
    assert.ok(ag.consent.ip && ag.consent.at, 'consent evidence is kept');
    assert.ok(!JSON.stringify(ag).includes(proofId), 'only a hash of the proof is retained');
    const detail = expect(await api('GET', `/api/admin/loans/${loanId}`, { token: uw.token }), 200);
    assert.equal(detail.agreement.kfsHash, kfsHash);
    assert.ok(detail.agreement.signedAt);
    assert.deepEqual(Object.keys(detail.agreement).sort(), ['kfsHash', 'signedAt'], 'consent details are not part of the admin view');

    // frozen
    const again = expect(await kfs(c, loanId), 200);
    assert.deepEqual([again.signed, again.kfsHash], [true, kfsHash]);
    expect(await start({ kfsHash }), 409, 'ALREADY_SIGNED');
    expect(await api('POST', `/api/loans/${loanId}/cancel`, { token: c.token }), 409, 'CANNOT_CANCEL');
    expect(await api('POST', `/api/admin/loans/${loanId}/return`, { token: uw.token, body: { fields: ['nominee'], reason: 'Please recheck' } }), 409, 'FIELD_NOT_RETURNABLE');
    expect(await api('POST', `/api/admin/loans/${loanId}/return`, { token: uw.token, body: { fields: ['bank'], reason: 'Please recheck' } }), 409, 'FIELD_NOT_RETURNABLE');
    assert.equal((await db().collection('audit_events').where('type', '==', 'esign_completed').get()).docs.filter((d) => d.data().meta.loanId === loanId).length, 1);
  });

  await t.test('EMI start: office EMI days + the customer\'s this/next month choice are signed, frozen, and drive the schedule', async () => {
    // the office sets the EMI days (monthly: one day; every 15 days: two days); bad values are refused
    const sa = await admin('super_admin'); // config.manage
    for (const bad of [{ monthlyDay: 0 }, { monthlyDay: 29 }, { biweeklyDays: [5] }, { biweeklyDays: [20, 5] }, { biweeklyDays: [5, 8] }, { biweeklyDays: [1, 25] }]) {
      expect(await api('PUT', '/api/admin/config/lending-policy', { token: sa.token, body: { emiDates: bad, reason: 'Testing bad EMI days' } }), 400, 'VALIDATION_ERROR');
    }
    for (const who of [uw, adm]) expect(await api('PUT', '/api/admin/config/lending-policy', { token: who.token, body: { emiDates: { monthlyDay: 15 }, reason: 'Not allowed for this role' } }), 403, 'FORBIDDEN');
    const set = expect(await api('PUT', '/api/admin/config/lending-policy', { token: sa.token, body: { emiDates: { monthlyDay: 15 }, reason: 'EMI on the 15th from now on' } }), 200);
    assert.deepEqual(set.emiDates, { monthlyDay: 15, biweeklyDays: [5, 20] });

    const { c, loanId } = await approved();
    expect(await emiStart(c, loanId), 409, 'KFS_NOT_READY'); // bank not verified yet
    expect(await bank(c, loanId), 200);
    expect(await verifyBank(loanId), 200);
    const before = expect(await kfs(c, loanId), 200);
    assert.deepEqual(before.emiChoice, { frequency: 'monthly', days: [15], selected: null });
    assert.equal(before.kfs.repayment.emiPlan, null);
    expect(await api('POST', `/api/loans/${loanId}/esign/start`, { token: c.token, body: { kfsHash: before.kfsHash } }), 409, 'EMI_START_REQUIRED');
    for (const bad of [{}, { start: 'tomorrow' }, { start: 'this_month', extra: 1 }]) {
      expect(await api('POST', `/api/loans/${loanId}/emi-start`, { token: c.token, body: bad }), 400, 'VALIDATION_ERROR');
    }
    expect(await emiStart(await customer(uniq('em')), loanId), 404, 'NOT_FOUND');

    const chosen = expect(await emiStart(c, loanId, 'this_month'), 200);
    assert.notEqual(chosen.kfsHash, before.kfsHash, 'the choice is part of what is signed');
    assert.deepEqual(chosen.kfs.repayment.emiPlan, { start: 'this_month', days: [15] });
    assert.match(chosen.kfs.repayment.firstDueRule, /15th of every month/);
    assert.equal(chosen.emiChoice.selected, 'this_month');
    const changed = expect(await emiStart(c, loanId, 'next_month'), 200);
    assert.notEqual(changed.kfsHash, chosen.kfsHash, 'can change their mind before signing');

    // the office changes its EMI day after the customer chose: the customer's plan keeps the day they saw
    expect(await api('PUT', '/api/admin/config/lending-policy', { token: sa.token, body: { emiDates: { monthlyDay: 3 }, reason: 'Change after the choice' } }), 200);
    const still = expect(await kfs(c, loanId), 200);
    assert.deepEqual([still.kfsHash, still.kfs.repayment.emiPlan.days], [changed.kfsHash, [15]]);

    const { proofId } = expect(await api('POST', `/api/loans/${loanId}/esign/start`, { token: c.token, body: { kfsHash: changed.kfsHash } }), 201);
    expect(await api('POST', `/api/loans/${loanId}/esign/verify`, { token: c.token, body: { kfsHash: changed.kfsHash, proofId, otp: '123456' } }), 200);
    expect(await emiStart(c, loanId, 'this_month'), 409, 'ALREADY_SIGNED'); // frozen

    // payout builds the schedule on the 15th, starting next month
    const starter = await admin('admin'); const confirmer = await admin('admin');
    expect(await api('POST', `/api/admin/loans/${loanId}/disbursement/start`, { token: starter.token, body: {} }), 200);
    expect(await api('POST', `/api/admin/loans/${loanId}/disbursement/confirm`, { token: confirmer.token, headers: idem(), body: { utr: `U${Date.now()}EMI1`, amountPaise: 945_000 } }), 200);
    const sched = expect(await api('GET', `/api/loans/${loanId}/schedule`, { token: c.token }), 200);
    const dates = sched.installments.map((i) => i.dueDate);
    const ist = new Date(Date.now() + 330 * 60_000);
    const firstMonth = new Date(Date.UTC(ist.getUTCFullYear(), ist.getUTCMonth() + 1, 15)).toISOString().slice(0, 10);
    assert.equal(dates[0], firstMonth, 'next month, on the signed EMI day');
    assert.ok(dates.every((d) => d.endsWith('-15')), 'every EMI on the 15th');
    expect(await api('PUT', '/api/admin/config/lending-policy', { token: sa.token, body: { emiDates: { monthlyDay: 5 }, reason: 'Back to the default day' } }), 200);
  });

  await t.test('e-sign: a proof is single-use and cannot move to another loan', async () => {
    const a = await approved(); const b = await approved();
    for (const x of [a, b]) { expect(await bank(x.c, x.loanId), 200); expect(await verifyBank(x.loanId), 200); expect(await emiStart(x.c, x.loanId), 200); }
    const ka = expect(await kfs(a.c, a.loanId), 200).kfsHash;
    const kb = expect(await kfs(b.c, b.loanId), 200).kfsHash;
    const { proofId } = expect(await api('POST', `/api/loans/${a.loanId}/esign/start`, { token: a.c.token, body: { kfsHash: ka } }), 201);
    // the same proof, presented by another customer for their own loan, is refused
    assert.equal((await api('POST', `/api/loans/${b.loanId}/esign/verify`, { token: b.c.token, body: { kfsHash: kb, proofId, otp: '123456' } })).status, 400);
    expect(await api('POST', `/api/loans/${a.loanId}/esign/verify`, { token: a.c.token, body: { kfsHash: ka, proofId, otp: '123456' } }), 200);
    assert.equal((await mine(b.c, b.loanId)).checklist.agreementSigned, false);
    const second = expect(await api('POST', `/api/loans/${b.loanId}/esign/start`, { token: b.c.token, body: { kfsHash: kb } }), 201).proofId;
    expect(await api('POST', `/api/loans/${b.loanId}/esign/verify`, { token: b.c.token, body: { kfsHash: kb, proofId: second, otp: '123456' } }), 200);
  });
});
