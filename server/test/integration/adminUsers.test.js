// Phase 3 M1: suspend / reactivate / archive a customer, soft-delete a finished loan. Run via: npm run test:emu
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
  const archive = (uid, body, who = adm) => api('POST', `/api/admin/users/${uid}/archive`, { token: who.token, body });
  const del = (loanId, body, who = adm) => api('DELETE', `/api/admin/loans/${loanId}`, { token: who.token, body });
  const auditsOf = async (type) => (await db().collection('audit_events').where('type', '==', type).get()).docs.map((d) => d.data());
  const SUSPEND = { action: 'suspend', reason: 'Suspicious repeated applications' };
  const REACTIVATE = { action: 'reactivate', reason: 'Checked with the customer' };
  const ARCHIVE = { reason: 'Customer asked to close the account', confirm: 'ARCHIVE' };
  const DELETE = { reason: 'Created in error during testing', confirm: 'DELETE' };

  await t.test('permissions: only admins with users.manage / loans.delete; validated input', async () => {
    const c = await customer(uniq('mp'));
    for (const who of [uw, sup]) {
      expect(await access(c.uid, SUSPEND, who), 403, 'FORBIDDEN');
      expect(await archive(c.uid, ARCHIVE, who), 403, 'FORBIDDEN');
      expect(await del(`ln_${'0'.repeat(24)}`, DELETE, who), 403, 'FORBIDDEN');
    }
    expect(await api('POST', `/api/admin/users/${c.uid}/access`, { token: c.token, body: SUSPEND }), 403, 'FORBIDDEN');
    expect(await api('POST', `/api/admin/users/${c.uid}/access`, { body: SUSPEND }), 401);
    for (const body of [{ action: 'suspend' }, { action: 'ban', reason: 'abusive customer' }, { ...SUSPEND, extra: 1 }, { action: 'suspend', reason: 'no' }]) {
      expect(await access(c.uid, body), 400, 'VALIDATION_ERROR');
    }
    for (const body of [{ reason: 'Customer asked to close the account' }, { ...ARCHIVE, confirm: 'archive' }, { ...ARCHIVE, confirm: 'DELETE' }]) {
      expect(await archive(c.uid, body), 400, 'VALIDATION_ERROR'); // the confirmation word is enforced by the server too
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
    expect(await api('POST', '/api/referrals/start', { token: c.token, body: { name: 'Ravi Kumar', phone: '9811112222' } }), 403, 'ACCOUNT_SUSPENDED');
    expect(await api('PATCH', '/api/profile', { token: c.token, body: { firstName: 'Zed' } }), 403, 'ACCOUNT_SUSPENDED');
    expect(await api('POST', '/api/profile/edit-requests', { token: c.token, body: {} }), 403, 'ACCOUNT_SUSPENDED');

    const back = expect(await access(c.uid, REACTIVATE), 200);
    assert.equal(back.accountStatus, 'active', 'the status before suspension is restored');
    expect(await access(c.uid, REACTIVATE), 200); // idempotent
    assert.equal((await db().doc(`users/${c.uid}`).get()).data().statusBeforeSuspension, null);
    assert.ok((await auditsOf('account_reactivated')).some((a) => a.meta.customerUid === c.uid));
    expect(await api('POST', '/api/loans', { token: c.token, headers: idem(), body: L.applyBody(product.productId) }), 409, 'ACTIVE_LOAN_EXISTS'); // writes reach the loan rules again
  });

  await t.test('archive: refused while a loan is open; then removes sign-in only, keeps every record, frees phone + email', async () => {
    const phone = `+9198${String(Date.now()).slice(-8)}`;
    const email = `${uniq('e')}@mail.test`;
    const c = await customer(uniq('me'), { phone, email, address: { line1: '12 MG Road', city: 'Pune' } });
    await db().doc(`phone_index/${phone}`).set({ uid: c.uid });
    await db().doc(`email_index/${email}`).set({ uid: c.uid });
    await db().doc(`device_bindings/${c.uid}/devices/dev1`).set({ deviceId: 'dev1' });
    await db().doc(`profile_edit_requests/per_${c.uid}`).set({ requestId: `per_${c.uid}`, uid: c.uid, status: 'pending' });
    const loan = await L.applied(h, c, product.productId);
    expect(await archive(c.uid, ARCHIVE), 409, 'OPEN_LOAN_EXISTS');
    assert.ok((await auth().getUser(c.uid)).uid, 'nothing was done: sign-in still exists');

    expect(await api('POST', `/api/loans/${loan.loanId}/cancel`, { token: c.token }), 200);
    const before = (await db().doc(`users/${c.uid}`).get()).data();
    assert.equal(expect(await archive(c.uid, ARCHIVE), 200).accountStatus, 'archived');
    const u = (await db().doc(`users/${c.uid}`).get()).data();
    for (const f of ['phone', 'email', 'firstName', 'lastName', 'dob', 'address']) assert.deepEqual(u[f], before[f], `${f} kept`);
    assert.deepEqual([u.accountStatus, u.archivedBy, u.statusBeforeArchive, u.archiveReason], ['archived', adm.adminId, before.accountStatus, ARCHIVE.reason]);
    assert.equal((await db().doc(`phone_index/${phone}`).get()).exists, false, 'the phone number can register again (as a new customer)');
    assert.equal((await db().doc(`email_index/${email}`).get()).exists, false, 'so can the email');
    assert.equal((await db().collection(`device_bindings/${c.uid}/devices`).get()).size, 1, 'device record kept');
    assert.equal((await db().doc(`profile_edit_requests/per_${c.uid}`).get()).data().status, 'cancelled', 'pending edit request leaves the queue, record kept');
    await assert.rejects(auth().getUser(c.uid), (e) => e.code === 'auth/user-not-found', 'sign-in deleted');
    expect(await api('GET', '/api/loans', { token: c.token }), 401); // the old token is dead
    const kept = (await db().doc(`loans/${loan.loanId}`).get()).data();
    assert.deepEqual([kept.uid, kept.status], [c.uid, 'CANCELLED'], 'the loan record is kept');
    const a = (await auditsOf('user_archived')).find((x) => x.meta.customerUid === c.uid);
    assert.equal(a.uid, adm.adminId);

    // staff find it under the Archived filter, with its details; the other lists leave it out
    const ids = async (q) => expect(await api('GET', `/api/admin/customers?limit=50${q}`, { token: sup.token }), 200).customers.map((x) => x.uid);
    assert.ok((await ids('&status=archived')).includes(c.uid), 'listed under Archived');
    assert.ok(!(await ids('')).includes(c.uid), 'not in All');
    const dossier = expect(await api('GET', `/api/admin/customers/${c.uid}`, { token: sup.token }), 200);
    assert.deepEqual([dossier.customer.name, dossier.customer.accountStatus, dossier.loans.length], [`${before.firstName} ${before.lastName}`.trim(), 'archived', 1]);

    expect(await archive(c.uid, ARCHIVE), 200); // idempotent
    expect(await access(c.uid, SUSPEND), 409, 'ACCOUNT_ARCHIVED');
    assert.equal((await auditsOf('user_archived')).filter((x) => x.meta.customerUid === c.uid).length, 1, 'archived once');
  });

  await t.test('force archive: an application not paid out is cancelled; a paid-out loan is kept with its dues', async () => {
    const lp = async (uid) => (await db().doc(`lending_profiles/${uid}`).get()).data();
    // before payout: the application is cancelled, the loan lock released, the person archived
    const c1 = await customer(uniq('fa'));
    const applied = await L.applied(h, c1, product.productId);
    expect(await archive(c1.uid, ARCHIVE), 409, 'OPEN_LOAN_EXISTS');
    expect(await archive(c1.uid, { ...ARCHIVE, force: true }), 200);
    const l1 = (await db().doc(`loans/${applied.loanId}`).get()).data();
    assert.deepEqual([l1.status, l1.cancelledBy], ['CANCELLED', adm.adminId]);
    assert.equal((await lp(c1.uid)).activeLoanId, null, 'loan lock released');
    assert.equal((await db().doc(`users/${c1.uid}`).get()).data().accountStatus, 'archived');
    await assert.rejects(auth().getUser(c1.uid), 'sign-in deleted');
    const a1 = (await auditsOf('user_archived')).find((x) => x.meta.customerUid === c1.uid);
    assert.deepEqual([a1.meta.force, a1.meta.loanId, a1.meta.loanAction], [true, applied.loanId, 'cancelled']);

    // paid out: the loan stays ACTIVE with its dues and records, the person is archived
    const c2 = await customer(uniq('fb'));
    const loanId = await L.activeLoan(h, { starter: adm, confirmer: adm2, verifier: uw }, c2, product.productId);
    const before = (await db().doc(`loans/${loanId}`).get()).data();
    expect(await archive(c2.uid, { ...ARCHIVE, force: true }), 200);
    const l2 = (await db().doc(`loans/${loanId}`).get()).data();
    assert.deepEqual([l2.status, l2.summary.outstandingPaise], ['ACTIVE', before.summary.outstandingPaise]);
    assert.equal((await db().doc(`users/${c2.uid}`).get()).data().accountStatus, 'archived');
    const a2 = (await auditsOf('user_archived')).find((x) => x.meta.customerUid === c2.uid);
    assert.equal(a2.meta.loanAction, 'kept');
    expect(await archive(c2.uid, { ...ARCHIVE, force: 'yes' }), 400, 'VALIDATION_ERROR');
  });

  await t.test('legacy erased accounts: archive is a no-op and they are listed under Archived', async () => {
    const c = await customer(uniq('lg'));
    await db().doc(`users/${c.uid}`).update({ accountStatus: 'erased', firstName: null, lastName: null });
    assert.equal(expect(await archive(c.uid, ARCHIVE), 200).accountStatus, 'erased');
    expect(await access(c.uid, SUSPEND), 409, 'ACCOUNT_ERASED');
    const list = expect(await api('GET', '/api/admin/customers?limit=50&status=archived', { token: adm.token }), 200).customers;
    assert.ok(list.some((x) => x.uid === c.uid));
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
