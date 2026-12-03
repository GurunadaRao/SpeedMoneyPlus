// Needs the Firestore emulator: npm run test:emu
const test = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const { initializeTestEnvironment, assertFails, assertSucceeds } = require('@firebase/rules-unit-testing');
const { doc, getDoc, setDoc } = require('firebase/firestore');

test('firestore.rules', { skip: !process.env.FIRESTORE_EMULATOR_HOST && 'run via npm run test:emu' }, async (t) => {
  const env = await initializeTestEnvironment({
    projectId: 'demo-rules',
    firestore: { rules: fs.readFileSync(path.join(__dirname, '../../firestore.rules'), 'utf8') },
  });
  t.after(() => env.cleanup());

  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'users/u1'), { uid: 'u1' });
    await setDoc(doc(db, 'users/u1/notifications/n1'), { read: false });
    await setDoc(doc(db, 'onboarding_sessions/u1'), { uid: 'u1' });
    await setDoc(doc(db, 'device_bindings/u1/devices/d1'), { deviceId: 'd1' });
    await setDoc(doc(db, 'profile_edit_requests/r1'), { uid: 'u1' });
    await setDoc(doc(db, 'profile_edit_locks/u1'), {});
    await setDoc(doc(db, 'auth_proofs/p1'), {});
    await setDoc(doc(db, 'device_events/u1/events/e1'), {});
    await setDoc(doc(db, 'admins/adm_1'), { adminId: 'adm_1' });
    await setDoc(doc(db, 'admin_credentials/adm_1'), { hash: 'h' });
    await setDoc(doc(db, 'admin_email_index/a@x.in'), { adminId: 'adm_1' });
  });

  const alice = env.authenticatedContext('u1').firestore();
  const bob = env.authenticatedContext('u2').firestore();
  const anon = env.unauthenticatedContext().firestore();

  for (const p of ['users/u1', 'users/u1/notifications/n1', 'onboarding_sessions/u1', 'device_bindings/u1/devices/d1', 'profile_edit_requests/r1']) {
    await t.test(`owner reads ${p}`, () => assertSucceeds(getDoc(doc(alice, p))));
    await t.test(`other user cannot read ${p}`, () => assertFails(getDoc(doc(bob, p))));
    await t.test(`anonymous cannot read ${p}`, () => assertFails(getDoc(doc(anon, p))));
    await t.test(`owner cannot write ${p}`, () => assertFails(setDoc(doc(alice, p), { x: 1 })));
  }
  // Admin collections are server-only even for the admin themself (signed in with role=admin, uid=adminId):
  // the admin app talks to the API, never to Firestore, so a stolen admin token cannot read hashes or edit its own role.
  const adm = env.authenticatedContext('adm_1', { role: 'admin' }).firestore();
  for (const p of ['admins/adm_1', 'admin_credentials/adm_1', 'admin_email_index/a@x.in']) {
    for (const [who, c] of [['admin (own record)', adm], ['customer', alice], ['anonymous', anon]]) {
      await t.test(`${who} cannot read ${p}`, () => assertFails(getDoc(doc(c, p))));
      await t.test(`${who} cannot write ${p}`, () => assertFails(setDoc(doc(c, p), { role: 'super_admin' })));
    }
  }
  // Loan lifecycle: server-only for everyone, including the loan's own customer and any signed-in staff role.
  const loanPaths = ['agents/agt_1', 'loan_products/lp_1', 'loan_charges/platform_charge', 'loans/ln_1', 'loan_pii/ln_1',
    'loan_documents/d1', 'loan_agreements/ln_1', 'loan_schedules/ln_1/installments/1', 'loan_payments/pay_1',
    'loan_timeline/ln_1/events/e1', 'lending_profiles/u1', 'referrals/ref_1', 'payment_orders/o1', 'webhook_events/w1',
    'cash_handovers/hov_1', 'payment_refs/online_abc', 'utr_index/HDFCR5000001'];
  await env.withSecurityRulesDisabled(async (ctx) => {
    for (const p of loanPaths) await setDoc(doc(ctx.firestore(), p), { uid: 'u1', ownerUid: 'u1' });
  });
  const staff = [['admin', env.authenticatedContext('adm_1', { role: 'admin' }).firestore()], ['agent', env.authenticatedContext('agt_1', { role: 'agent' }).firestore()]];
  for (const p of loanPaths) {
    for (const [who, c] of [['owner', alice], ['other user', bob], ['anonymous', anon], ...staff]) {
      await t.test(`${who} cannot read ${p}`, () => assertFails(getDoc(doc(c, p))));
      await t.test(`${who} cannot write ${p}`, () => assertFails(setDoc(doc(c, p), { status: 'ACTIVE' })));
    }
  }
  for (const p of ['profile_edit_locks/u1', 'auth_proofs/p1', 'device_events/u1/events/e1', 'phone_index/+911234567890']) {
    await t.test(`server-only ${p}`, async () => {
      await assertFails(getDoc(doc(alice, p)));
      await assertFails(setDoc(doc(alice, p), { x: 1 }));
    });
  }
});
