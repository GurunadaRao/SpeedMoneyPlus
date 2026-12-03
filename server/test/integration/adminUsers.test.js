// Phase 3 M1: suspend / reactivate / erase a customer, soft-delete a finished loan. Run via: npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq, idem } = require('../helpers/emu');
const L = require('../helpers/loans');

test('admin account & record control', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, db, auth } = h;
  const adm = await admin('admin');
  const adm2 = await admin('admin', `admin2-${uniq('a')}@loan-test.in`);
  const uw = await admin('underwriter');
  const sup = await admin('support');
  const product = await L.newProduct(h, adm);

  const access = (uid, body, who = adm) => api('POST', `/api/admin/users/${uid}/access`, { token: who.token, body });
  const erase = (uid, body, who = adm) => api('POST', `/api/admin/users/${uid}/erase`, { token: who.token, body });
  const del = (loanId, body, who = adm) => api('DELETE', `/api/admin/loans/${loanId}`, { token: who.token, body });
  const auditsOf = async (type) => (await db().collection('audit_events').where('type', '==', type).get()).docs.map((d) => d.data());
  const SUSPEND = { action: 'suspend', reason: 'Suspicious repeated applications' };
  const REACTIVATE = { action: 'reactivate', reason: 'Checked with the customer' };
  const ERASE = { reason: 'Customer asked for erasure', confirm: 'DELETE' };
  const DELETE = { reason: 'Created in error during testing', confirm: 'DELETE' };

  await t.test('permissions: only admins with users.manage / loans.delete; validated input', async () => {
    const c = await customer(uniq('mp'));
    for (const who of [uw, sup]) {
      expect(await access(c.uid, SUSPEND, who), 403, 'FORBIDDEN');
      expect(await erase(c.uid, ERASE, who), 403, 'FORBIDDEN');
      expect(await del(`ln_${'0'.repeat(24)}`, DELETE, who), 403, 'FORBIDDEN');
    }
    expect(await api('POST', `/api/admin/users/${c.uid}/access`, { token: c.token, body: SUSPEND }), 403, 'FORBIDDEN');
    expect(await api('POST', `/api/admin/users/${c.uid}/access`, { body: SUSPEND }), 401);
    for (const body of [{ action: 'suspend' }, { action: 'ban', reason: 'abusive customer' }, { ...SUSPEND, extra: 1 }, { action: 'suspend', reason: 'no' }]) {
      expect(await access(c.uid, body), 400, 'VALIDATION_ERROR');
    }
    for (const body of [{ reason: 'Customer asked for erasure' }, { ...ERASE, confirm: 'delete' }, { ...ERASE, confirm: 'YES' }]) {
      expect(await erase(c.uid, body), 400, 'VALIDATION_ERROR'); // the typed confirmation is enforced by the server too
    }
    expect(await access('no-such-user-123', SUSPEND), 404, 'NOT_FOUND');
    expect(await access(adm.adminId, SUSPEND), 404, 'NOT_FOUND'); // staff are not customers
    assert.equal((await db().doc(`users/${c.uid}`).get()).data().accountStatus, 'pending_kyc', 'nothing changed');
  });

  await t.test('suspend: reads and repayments still work, every other write is refused; reactivate restores', async () => {
    const c = await customer(uniq('ms'));
    const loanId = await L.activeLoan(h, { starter: adm, confirmer: adm2, verifier: uw }, c, product.productId);
    const out = expect(await access(c.uid, SUSPEND), 200);
    assert.equal(out.accountStatus, 'suspended');
    expect(await access(c.uid, SUSPEND), 200); // idempotent
    const u = (await db().doc(`users/${c.uid}`).get()).data();
    assert.deepEqual([u.accountStatus, u.statusBeforeSuspension, u.suspendedBy], ['suspended', 'active', adm.adminId]);
    assert.equal((await db().collection(`users/${c.uid}/notifications`).where('type', '==', 'account_suspended').get()).size, 1, 'one notice, not two');
    assert.ok((await auditsOf('account_suspended')).some((a) => a.meta.customerUid === c.uid && a.uid === adm.adminId));

    expect(await api('GET', '/api/loans', { token: c.token }), 200);
    expect(await api('GET', `/api/loans/${loanId}/schedule`, { token: c.token }), 200);
    expect(await api('GET', '/api/profile', { token: c.token }), 200);
    expect(await api('POST', '/api/loans/quote', { token: c.token, body: { productId: product.productId, principalPaise: 1_000_000, tenureMonths: 6, frequency: 'monthly' } }), 200);
    expect(await api('POST', `/api/loans/${loanId}/payments/order`, { token: c.token, body: {} }), 201); // can still repay
    expect(await api('POST', '/api/loans', { token: c.token, headers: idem(), body: L.applyBody(product.productId) }), 403, 'ACCOUNT_SUSPENDED');
    expect(await api('POST', '/api/referrals/start', { token: c.token, body: { phone: '9811112222' } }), 403, 'ACCOUNT_SUSPENDED');
    expect(await api('PATCH', '/api/profile', { token: c.token, body: { firstName: 'Zed' } }), 403, 'ACCOUNT_SUSPENDED');
    expect(await api('POST', '/api/profile/edit-requests', { token: c.token, body: {} }), 403, 'ACCOUNT_SUSPENDED');

    const back = expect(await access(c.uid, REACTIVATE), 200);
    assert.equal(back.accountStatus, 'active', 'the status before suspension is restored');
    expect(await access(c.uid, REACTIVATE), 200); // idempotent
    assert.equal((await db().doc(`users/${c.uid}`).get()).data().statusBeforeSuspension, null);
    assert.ok((await auditsOf('account_reactivated')).some((a) => a.meta.customerUid === c.uid));
    expect(await api('POST', '/api/loans', { token: c.token, headers: idem(), body: L.applyBody(product.productId) }), 409, 'ACTIVE_LOAN_EXISTS'); // writes reach the loan rules again
  });

  await t.test('erase: refused while a loan is open; then removes the person, keeps the financial record', async () => {
    const phone = `+9198${String(Date.now()).slice(-8)}`;
    const c = await customer(uniq('me'), { phone, email: `${uniq('e')}@mail.test`, address: { line1: '12 MG Road', city: 'Pune' } });
    await db().doc(`phone_index/${phone}`).set({ uid: c.uid });
    await db().doc(`device_bindings/${c.uid}/devices/dev1`).set({ deviceId: 'dev1' });
    const loan = await L.applied(h, c, product.productId);
    expect(await erase(c.uid, ERASE), 409, 'OPEN_LOAN_EXISTS');
    assert.ok((await auth().getUser(c.uid)).uid, 'nothing was done: sign-in still exists');

    expect(await api('POST', `/api/loans/${loan.loanId}/cancel`, { token: c.token }), 200);
    expect(await erase(c.uid, ERASE), 200);
    const u = (await db().doc(`users/${c.uid}`).get()).data();
    for (const f of ['phone', 'email', 'firstName', 'lastName', 'dob', 'address']) assert.equal(u[f], null, `${f} cleared`);
    assert.deepEqual([u.accountStatus, u.erasedBy], ['erased', adm.adminId]);
    assert.equal((await db().doc(`phone_index/${phone}`).get()).exists, false, 'the phone number can register again');
    assert.equal((await db().collection(`device_bindings/${c.uid}/devices`).get()).size, 0);
    await assert.rejects(auth().getUser(c.uid), (e) => e.code === 'auth/user-not-found', 'sign-in deleted');
    expect(await api('GET', '/api/loans', { token: c.token }), 401); // the old token is dead
    const kept = (await db().doc(`loans/${loan.loanId}`).get()).data();
    assert.deepEqual([kept.uid, kept.status], [c.uid, 'CANCELLED'], 'the loan record is kept permanently');
    const a = (await auditsOf('user_erased')).find((x) => x.meta.customerUid === c.uid);
    assert.equal(a.uid, adm.adminId);

    expect(await erase(c.uid, ERASE), 200); // idempotent
    expect(await access(c.uid, SUSPEND), 409, 'ACCOUNT_ERASED');
    assert.equal((await auditsOf('user_erased')).filter((x) => x.meta.customerUid === c.uid).length, 1, 'erased once');
  });

  await t.test('delete loan: only when finished; hidden from the customer, kept and badged for staff', async () => {
    const c = await customer(uniq('md'));
    const loan = await L.applied(h, c, product.productId);
    expect(await del(loan.loanId, DELETE), 409, 'LOAN_NOT_TERMINAL');
    expect(await del(loan.loanId, { reason: 'Created in error during testing' }), 400, 'VALIDATION_ERROR');
    expect(await del(`ln_${'0'.repeat(24)}`, DELETE), 404, 'NOT_FOUND');
    expect(await api('POST', `/api/loans/${loan.loanId}/cancel`, { token: c.token }), 200);

    const out = expect(await del(loan.loanId, DELETE), 200);
    assert.ok(out.deletedAt && out.deletedBy === adm.adminId && out.deleteReason === DELETE.reason);
    const again = expect(await del(loan.loanId, DELETE), 200); // idempotent
    assert.equal(again.version, out.version, 'no second write');

    expect(await api('GET', `/api/loans/${loan.loanId}`, { token: c.token }), 404, 'NOT_FOUND');
    expect(await api('GET', `/api/loans/${loan.loanId}/timeline`, { token: c.token }), 404, 'NOT_FOUND');
    assert.ok(!expect(await api('GET', '/api/loans', { token: c.token }), 200).loans.some((l) => l.loanId === loan.loanId));
    const staff = expect(await api('GET', `/api/admin/loans/${loan.loanId}`, { token: uw.token }), 200);
    assert.ok((staff.loan || staff).deletedAt, 'staff still see it, marked deleted');
    const stored = (await db().doc(`loans/${loan.loanId}`).get()).data();
    assert.equal(stored.status, 'CANCELLED', 'status is unchanged: deletion is a marker, not a state');
    assert.equal((await auditsOf('loan_deleted')).filter((x) => x.meta.loanId === loan.loanId).length, 1);
    expect(await api('POST', '/api/loans', { token: c.token, headers: idem(), body: L.applyBody(product.productId) }), 201); // the customer can apply again
  });
});
