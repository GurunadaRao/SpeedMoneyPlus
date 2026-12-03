// Admin auth end-to-end over HTTP against the Firebase Auth + Firestore emulators: npm run test:emu
process.env.NODE_ENV = 'test'; // before config loads: disables rate limiters
const test = require('node:test');
const assert = require('node:assert');

const EMU = process.env.FIRESTORE_EMULATOR_HOST && process.env.FIREBASE_AUTH_EMULATOR_HOST;
const PW = 'Sup3r-Secret-Pass';

test('admin auth', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const config = require('../../src/config');
  const app = require('../../src/app');
  const { auth, db } = require('../../src/config/firebase');
  const repo = require('../../src/admin/admin.repository');
  const hasher = require('../../src/lib/passwordHasher');

  const server = app.listen(0);
  t.after(() => server.close());
  const base = `http://127.0.0.1:${server.address().port}`;
  const api = async (method, path, { token, body, raw } = {}) => {
    const r = await fetch(base + path, {
      method,
      headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
      body: raw ?? (body ? JSON.stringify(body) : undefined),
    });
    const text = await r.text();
    return { status: r.status, text, body: text ? JSON.parse(text) : {} };
  };
  const expect = (r, status, code) => {
    assert.equal(r.status, status, r.text);
    if (code) assert.equal(r.body.error?.code, code, r.text);
    return r.body;
  };
  const signIn = async (customToken) => {
    const r = await fetch(
      `http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}/identitytoolkit.googleapis.com/v1/accounts:signInWithCustomToken?key=fake`,
      { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ token: customToken, returnSecureToken: true }) },
    );
    return (await r.json()).idToken;
  };
  const login = (email, password) => api('POST', '/api/admin/auth/login', { body: { email, password } });
  const mk = async (email, extra = {}) => {
    const id = await repo.create({ email, name: 'Test Admin', role: 'admin', passwordRecord: await hasher.hash(PW), ...extra });
    return id;
  };

  const adminId = await mk('Asha@SpeedMoney.in');

  await t.test('data layout: separate collections, hash only in admin_credentials', async () => {
    const profile = (await db().doc(`admins/${adminId}`).get()).data();
    assert.equal(profile.emailLower, 'asha@speedmoney.in');
    assert.equal(profile.status, 'active');
    assert.ok(!('hash' in profile) && !('salt' in profile) && !('password' in profile));
    const cred = (await db().doc(`admin_credentials/${adminId}`).get()).data();
    assert.equal(cred.algo, 'scrypt');
    assert.ok(cred.hash && cred.salt && cred.params.N);
    assert.equal((await db().doc('admin_email_index/asha@speedmoney.in').get()).data().adminId, adminId);
    assert.equal((await db().doc(`users/${adminId}`).get()).exists, false, 'admins never live in users');
  });

  await t.test('duplicate email (case-insensitive) is refused atomically', async () => {
    await assert.rejects(mk('ASHA@speedmoney.in'), (e) => e.code === 'EMAIL_IN_USE');
    assert.equal((await db().collection('admins').where('emailLower', '==', 'asha@speedmoney.in').get()).size, 1);
  });

  let idToken;
  await t.test('login → ID token → /me; email is case-insensitive', async () => {
    const body = expect(await login('  ASHA@speedmoney.IN ', PW), 200);
    assert.deepEqual(Object.keys(body.admin).sort(), ['adminId', 'email', 'name', 'role']);
    assert.ok(!JSON.stringify(body).match(/hash|salt|failedAttempts|lockedUntil/));
    idToken = await signIn(body.customToken);
    const me = expect(await api('GET', '/api/admin/auth/me', { token: idToken }), 200);
    assert.equal(me.admin.adminId, adminId);
    assert.equal((await db().doc(`admins/${adminId}`).get()).data().lastLoginAt instanceof Object, true);
    const types = (await db().collection('audit_events').where('uid', '==', adminId).get()).docs.map((d) => d.data().type);
    assert.ok(types.includes('admin_created') && types.includes('admin_login_succeeded'));
  });

  await t.test('unknown email and wrong password return the identical response', async () => {
    const a = await login('nobody@speedmoney.in', PW);
    const b = await login('asha@speedmoney.in', 'Wrong-Password-1');
    expect(a, 401, 'INVALID_CREDENTIALS');
    assert.deepEqual(a.body, b.body);
    assert.equal(a.status, b.status);
  });

  await t.test('input validation at the boundary', async () => {
    expect(await api('POST', '/api/admin/auth/login', { body: {} }), 400, 'VALIDATION_ERROR');
    expect(await login('not-an-email', PW), 400, 'VALIDATION_ERROR');
    expect(await login('asha@speedmoney.in', ''), 400, 'VALIDATION_ERROR');
    expect(await login('asha@speedmoney.in', 'x'.repeat(129)), 400, 'VALIDATION_ERROR');
    expect(await api('POST', '/api/admin/auth/login', { body: { email: 'asha@speedmoney.in', password: PW, role: 'super_admin' } }), 400, 'VALIDATION_ERROR');
    expect(await api('POST', '/api/admin/auth/login', { body: { email: { $ne: '' }, password: { $ne: '' } } }), 400, 'VALIDATION_ERROR');
    expect(await api('POST', '/api/admin/auth/login', { raw: '{bad json' }), 400);
  });

  await t.test('lockout after 5 failures: right password refused with the generic error; failure counter + audit', async () => {
    const id = await mk('lock@speedmoney.in');
    for (let i = 0; i < 5; i++) expect(await login('lock@speedmoney.in', 'Wrong-Password-1'), 401, 'INVALID_CREDENTIALS');
    const r = await login('lock@speedmoney.in', PW);
    expect(r, 401, 'INVALID_CREDENTIALS');
    assert.ok(!r.body.customToken);
    const cred = (await db().doc(`admin_credentials/${id}`).get()).data();
    assert.ok(cred.lockedUntil.toMillis() > Date.now());
    const types = (await db().collection('audit_events').where('uid', '==', id).get()).docs.map((d) => d.data().type);
    assert.equal(types.filter((x) => x === 'admin_login_failed').length, 4);
    assert.ok(types.includes('admin_locked'));
    // lock expires
    await db().doc(`admin_credentials/${id}`).update({ lockedUntil: new Date(Date.now() - 1000) });
    expect(await login('lock@speedmoney.in', PW), 200);
  });

  await t.test('a few failures then success resets the counter', async () => {
    const id = await mk('reset@speedmoney.in');
    for (let i = 0; i < 3; i++) await login('reset@speedmoney.in', 'Wrong-Password-1');
    assert.equal((await db().doc(`admin_credentials/${id}`).get()).data().failedAttempts, 3);
    expect(await login('reset@speedmoney.in', PW), 200);
    assert.equal((await db().doc(`admin_credentials/${id}`).get()).data().failedAttempts, 0);
  });

  await t.test('concurrent wrong passwords are all counted (transactional counter)', async () => {
    const id = await mk('race@speedmoney.in');
    await Promise.all(Array.from({ length: 4 }, () => login('race@speedmoney.in', 'Wrong-Password-1')));
    assert.equal((await db().doc(`admin_credentials/${id}`).get()).data().failedAttempts, 4);
  });

  await t.test('suspended admin: cannot log in, and an existing token dies on the next request', async () => {
    const id = await mk('susp@speedmoney.in');
    const token = await signIn(expect(await login('susp@speedmoney.in', PW), 200).customToken);
    expect(await api('GET', '/api/admin/auth/me', { token }), 200);
    await db().doc(`admins/${id}`).update({ status: 'suspended' });
    expect(await api('GET', '/api/admin/auth/me', { token }), 401, 'UNAUTHENTICATED');
    expect(await login('susp@speedmoney.in', PW), 403, 'ACCOUNT_DISABLED');
    expect(await login('susp@speedmoney.in', 'Wrong-Password-1'), 401, 'INVALID_CREDENTIALS');
  });

  await t.test('logout revokes the token immediately (and is audited)', async () => {
    const id = await mk('out@speedmoney.in');
    const token = await signIn(expect(await login('out@speedmoney.in', PW), 200).customToken);
    // Firebase stores the revocation time in whole seconds; a token minted in the same second as the logout
    // is not "before" it. Real sessions are far older than that, so wait out the second boundary here.
    await new Promise((r) => setTimeout(r, 1100));
    assert.equal((await api('POST', '/api/admin/auth/logout', { token })).status, 204);
    expect(await api('GET', '/api/admin/auth/me', { token }), 401);
    expect(await api('GET', '/api/admin/profile-edit-requests', { token }), 401);
    const types = (await db().collection('audit_events').where('uid', '==', id).get()).docs.map((d) => d.data().type);
    assert.ok(types.includes('admin_logout'));
    expect(await login('out@speedmoney.in', PW), 200); // can sign in again afterwards
  });

  await t.test('absolute session limit', async () => {
    const was = config.policy.adminSessionHours;
    config.policy.adminSessionHours = -1;
    t.after(() => { config.policy.adminSessionHours = was; });
    expect(await api('GET', '/api/admin/auth/me', { token: idToken }), 401, 'SESSION_EXPIRED');
    config.policy.adminSessionHours = was;
    expect(await api('GET', '/api/admin/auth/me', { token: idToken }), 200);
  });

  await t.test('token separation: no bearer, garbage, customer token, forged admin claim without an admins doc', async () => {
    expect(await api('GET', '/api/admin/auth/me'), 401, 'UNAUTHENTICATED');
    expect(await api('GET', '/api/admin/auth/me', { token: 'garbage' }), 401);
    expect(await api('POST', '/api/admin/auth/logout'), 401);

    await auth().createUser({ uid: 'cust-1' });
    const customer = await signIn(await auth().createCustomToken('cust-1'));
    expect(await api('GET', '/api/admin/auth/me', { token: customer }), 403, 'FORBIDDEN');
    expect(await api('GET', '/api/admin/profile-edit-requests', { token: customer }), 403, 'FORBIDDEN');

    // admin token on a customer route
    expect(await api('GET', '/api/profile', { token: idToken }), 403, 'FORBIDDEN');

    // someone with a (hypothetically leaked) admin claim but no admin record gets nowhere
    await auth().createUser({ uid: 'ghost' });
    const ghost = await signIn(await auth().createCustomToken('ghost', { role: 'admin' }));
    expect(await api('GET', '/api/admin/auth/me', { token: ghost }), 401, 'UNAUTHENTICATED');
    expect(await api('GET', '/api/admin/profile-edit-requests', { token: ghost }), 401);
  });

  await t.test('no secret ever appears in an API response', async () => {
    const { text } = await api('GET', '/api/admin/auth/me', { token: idToken });
    const cred = (await db().doc(`admin_credentials/${adminId}`).get()).data();
    assert.ok(!text.includes(cred.hash) && !text.includes(cred.salt));
    const failed = await login('asha@speedmoney.in', 'Wrong-Password-1');
    assert.ok(!failed.text.includes(cred.hash));
  });
});
