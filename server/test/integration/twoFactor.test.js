// Admin 2FA (A6): enrol, sign in with a code, replay and lockout guards, recovery codes, disable, super-admin reset.
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq } = require('../helpers/emu');
const totp = require('../../src/admin/auth/totp');

const PW = 'Staff-Pass-12345';
const secretHolder = { secret: null };
const at = (offset) => totp.codeFor(secretHolder.secret, totp.stepAt(Date.now()) + offset);

test('admin two-factor authentication', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, db, signIn } = h;
  const sa = await admin('super_admin');
  const other = await admin('admin', `tf-o-${uniq('x')}@loan-test.in`);
  const email = `${uniq('tf')}@loan-test.in`;
  const made = expect(await api('POST', '/api/admin/staff', { token: sa.token, body: { email, name: 'Meera Nair', role: 'admin', password: PW } }), 201);
  const login = (body = { email, password: PW }) => api('POST', '/api/admin/auth/login', { body });
  const bearer = async () => ({ token: await signIn(expect(await login(), 200).customToken) });
  let me = await bearer();
  let recovery;

  await t.test('without 2FA the password alone signs in', async () => {
    assert.deepEqual(expect(await api('GET', '/api/admin/auth/2fa', { token: me.token }), 200), { enabled: false, recoveryCodesLeft: 0 });
  });

  await t.test('enrol: setup shows the secret once; a wrong code does not enable; the right one returns recovery codes', async () => {
    expect(await api('POST', '/api/admin/auth/2fa/enable', { token: me.token, body: { code: '123456' } }), 409, 'TWO_FACTOR_NOT_SET_UP');
    const s = expect(await api('POST', '/api/admin/auth/2fa/setup', { token: me.token, body: {} }), 201);
    secretHolder.secret = s.secret;
    assert.match(s.otpauthUri, /^otpauth:\/\/totp\//);
    const stored = (await db().doc(`admin_2fa/${made.adminId}`).get()).data();
    assert.ok(!JSON.stringify(stored).includes(s.secret), 'the secret is encrypted at rest');
    expect(await api('POST', '/api/admin/auth/2fa/enable', { token: me.token, body: { code: '000000' } }), 401, 'INVALID_CODE');
    expect(await api('POST', '/api/admin/auth/2fa/enable', { token: me.token, body: { code: 'abc' } }), 400, 'VALIDATION_ERROR');
    const on = expect(await api('POST', '/api/admin/auth/2fa/enable', { token: me.token, body: { code: at(-1) } }), 200);
    assert.equal(on.recoveryCodes.length, 8);
    recovery = on.recoveryCodes;
    assert.match(recovery[0], /^[A-Z2-7]{5}-[A-Z2-7]{5}$/);
    assert.ok(!JSON.stringify((await db().doc(`admin_2fa/${made.adminId}`).get()).data()).includes(recovery[0]), 'recovery codes are stored hashed');
    expect(await api('POST', '/api/admin/auth/2fa/setup', { token: me.token, body: {} }), 409, 'TWO_FACTOR_ALREADY_ENABLED');
    assert.deepEqual(expect(await api('GET', '/api/admin/auth/2fa', { token: me.token }), 200), { enabled: true, recoveryCodesLeft: 8 });
  });

  await t.test('sign-in now needs the second step; a used code cannot be replayed', async () => {
    const first = expect(await login(), 200);
    assert.equal(first.twoFactorRequired, true);
    assert.equal(first.customToken, undefined, 'no session until the second factor');
    assert.match(first.challengeToken, /^[a-f0-9]{64}$/);
    expect(await api('POST', '/api/admin/auth/2fa/verify', { body: { challengeToken: first.challengeToken, code: '000000' } }), 401, 'INVALID_CODE');
    const code = at(0);
    const ok = expect(await api('POST', '/api/admin/auth/2fa/verify', { body: { challengeToken: first.challengeToken, code } }), 200);
    assert.ok(ok.customToken && ok.admin.adminId === made.adminId);
    expect(await api('GET', '/api/admin/auth/me', { token: await signIn(ok.customToken) }), 200);
    expect(await api('POST', '/api/admin/auth/2fa/verify', { body: { challengeToken: first.challengeToken, code } }), 401, 'INVALID_CHALLENGE'); // consumed
    const again = expect(await login(), 200);
    expect(await api('POST', '/api/admin/auth/2fa/verify', { body: { challengeToken: again.challengeToken, code } }), 401, 'INVALID_CODE'); // same step
  });

  await t.test('a wrong password never reveals 2FA; bad challenges and bodies are refused', async () => {
    expect(await login({ email, password: 'Wrong-Pass-12345' }), 401, 'INVALID_CREDENTIALS');
    expect(await api('POST', '/api/admin/auth/2fa/verify', { body: { challengeToken: 'f'.repeat(64), code: '123456' } }), 401, 'INVALID_CHALLENGE');
    expect(await api('POST', '/api/admin/auth/2fa/verify', { body: { challengeToken: 'x', code: '123456' } }), 400, 'VALIDATION_ERROR');
    const c = expect(await login(), 200);
    expect(await api('POST', '/api/admin/auth/2fa/verify', { body: { challengeToken: c.challengeToken } }), 400, 'VALIDATION_ERROR');
  });

  await t.test('five wrong codes kill the challenge, even for the right code', async () => {
    const c = expect(await login(), 200);
    for (let i = 0; i < 5; i++) expect(await api('POST', '/api/admin/auth/2fa/verify', { body: { challengeToken: c.challengeToken, code: '000000' } }), 401, 'INVALID_CODE');
    expect(await api('POST', '/api/admin/auth/2fa/verify', { body: { challengeToken: c.challengeToken, code: at(1) } }), 401, 'INVALID_CHALLENGE');
  });

  await t.test('a recovery code signs in once', async () => {
    const c = expect(await login(), 200);
    const ok = expect(await api('POST', '/api/admin/auth/2fa/verify', { body: { challengeToken: c.challengeToken, recoveryCode: recovery[0].toLowerCase() } }), 200);
    me = { token: await signIn(ok.customToken) };
    const c2 = expect(await login(), 200);
    expect(await api('POST', '/api/admin/auth/2fa/verify', { body: { challengeToken: c2.challengeToken, recoveryCode: recovery[0] } }), 401, 'INVALID_CODE');
    assert.equal(expect(await api('GET', '/api/admin/auth/2fa', { token: me.token }), 200).recoveryCodesLeft, 7);
  });

  await t.test('disable needs a valid factor; reset is super_admin only, not on yourself, and ends sessions', async () => {
    expect(await api('POST', '/api/admin/auth/2fa/disable', { token: me.token, body: {} }), 400, 'VALIDATION_ERROR');
    expect(await api('POST', '/api/admin/auth/2fa/disable', { token: me.token, body: { code: '000000' } }), 401, 'INVALID_CODE');
    expect(await api('POST', `/api/admin/staff/${made.adminId}/2fa/reset`, { token: other.token, body: { reason: 'Lost the phone' } }), 403, 'FORBIDDEN');
    expect(await api('POST', `/api/admin/staff/${sa.adminId}/2fa/reset`, { token: sa.token, body: { reason: 'Testing self reset' } }), 409, 'CANNOT_RESET_OWN');
    expect(await api('POST', `/api/admin/staff/${made.adminId}/2fa/reset`, { token: sa.token, body: { reason: 'no' } }), 400, 'VALIDATION_ERROR');
    expect(await api('POST', `/api/admin/staff/${made.adminId}/2fa/reset`, { token: sa.token, body: { reason: 'Lost the phone and codes' } }), 200);
    expect(await api('POST', `/api/admin/staff/${made.adminId}/2fa/reset`, { token: sa.token, body: { reason: 'Lost the phone and codes' } }), 409, 'TWO_FACTOR_NOT_ENABLED');
    assert.ok(expect(await login(), 200).customToken, 'password alone works again');
    me = await bearer();
    secretHolder.secret = expect(await api('POST', '/api/admin/auth/2fa/setup', { token: me.token, body: {} }), 201).secret;
    expect(await api('POST', '/api/admin/auth/2fa/enable', { token: me.token, body: { code: at(-1) } }), 200);
    expect(await api('POST', '/api/admin/auth/2fa/disable', { token: me.token, body: { code: at(1) } }), 200);
    assert.ok(expect(await login(), 200).customToken);
    const audited = (await db().collection('audit_events').where('uid', 'in', [made.adminId, sa.adminId]).get()).docs.map((d) => d.data().type);
    for (const type of ['admin_2fa_enabled', 'admin_2fa_failed', 'admin_2fa_disabled', 'admin_2fa_reset']) assert.ok(audited.includes(type), type);
  });
});
