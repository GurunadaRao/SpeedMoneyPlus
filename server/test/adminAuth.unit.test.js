// Pure logic, no Firebase: password hasher + login rules against in-memory fakes.
const test = require('node:test');
const assert = require('node:assert');
const hasher = require('../src/lib/passwordHasher');
const { createAdminAuthService } = require('../src/admin/auth/adminAuth.service');

const PW = 'Correct-Horse-9';

test('passwordHasher', async (t) => {
  const rec = await hasher.hash(PW);
  assert.equal(rec.algo, 'scrypt');
  assert.ok(!JSON.stringify(rec).includes(PW));
  assert.equal(await hasher.verify(PW, rec), true);
  assert.equal(await hasher.verify(PW + 'x', rec), false);
  assert.notEqual((await hasher.hash(PW)).hash, rec.hash, 'salted');
  assert.equal(await hasher.verify(PW, { ...rec, hash: 'not-base64!' }), false, 'malformed record is a non-match, not a throw');
  assert.equal(await hasher.verify(PW, {}), false);

  await t.test('policy', () => {
    assert.equal(hasher.policyViolation(PW), null);
    assert.ok(hasher.policyViolation('Short1a'));
    assert.ok(hasher.policyViolation('alllowercase1234'));
    assert.ok(hasher.policyViolation('NoDigitsHereAtAll'));
    assert.ok(hasher.policyViolation('Asha-Rao-1234567', ['asha']));
    assert.ok(hasher.policyViolation('A1a' + 'x'.repeat(200)));
  });
});

// In-memory repo that mirrors admin.repository's contract.
async function world(overrides = {}) {
  const admin = { adminId: 'adm_1', email: 'a@x.in', name: 'A', role: 'admin', status: 'active', ...overrides.admin };
  const credentials = { ...(await hasher.hash(PW)), failedAttempts: 0, lockedUntil: null };
  const log = [];
  let clock = 1_000_000;
  const repo = {
    findByEmail: async (e) => (e === 'a@x.in' ? { admin, credentials } : null),
    recordFailure: async (_id, { maxAttempts, lockMs }) => {
      credentials.failedAttempts += 1;
      const locked = credentials.failedAttempts >= maxAttempts;
      if (locked) { credentials.failedAttempts = 0; const until = clock + lockMs; credentials.lockedUntil = { toMillis: () => until }; }
      log.push(locked ? 'locked' : 'failed');
    },
    recordSuccess: async () => { credentials.failedAttempts = 0; credentials.lockedUntil = null; log.push('ok'); },
    recordLogout: async () => log.push('logout'),
  };
  const revoked = [];
  const tokens = { mint: async (id, role) => `tok:${id}:${role}`, revokeAll: async (id) => revoked.push(id) };
  const svc = createAdminAuthService({ repo, hasher, tokens, policy: { adminMaxFailedAttempts: 3, adminLockMin: 15 }, now: () => clock });
  return { svc, log, revoked, credentials, advance: (ms) => { clock += ms; } };
}

const code = (p) => p.then(() => 'resolved', (e) => `${e.status}:${e.code}`);
const login = (svc, password, email = 'a@x.in') => svc.login({ email, password, ip: '1.1.1.1' });

test('login: success returns token + public profile only', async () => {
  const { svc } = await world();
  const r = await login(svc, PW);
  assert.equal(r.customToken, 'tok:adm_1:admin');
  assert.deepEqual(Object.keys(r.admin).sort(), ['adminId', 'email', 'name', 'role']);
});

test('login: unknown email and wrong password are indistinguishable', async () => {
  const { svc } = await world();
  assert.equal(await code(login(svc, PW, 'nobody@x.in')), '401:INVALID_CREDENTIALS');
  assert.equal(await code(login(svc, 'Wrong-Password-1')), '401:INVALID_CREDENTIALS');
});

test('login: locks after N failures, even the right password is refused, then unlocks', async () => {
  const { svc, log, advance } = await world();
  for (let i = 0; i < 3; i++) assert.equal(await code(login(svc, 'Wrong-Password-1')), '401:INVALID_CREDENTIALS');
  assert.deepEqual(log, ['failed', 'failed', 'locked']);
  assert.equal(await code(login(svc, PW)), '401:INVALID_CREDENTIALS', 'locked: same generic error');
  advance(15 * 60_000 + 1);
  assert.equal(await code(login(svc, PW)), 'resolved');
});

test('login: success clears earlier failures', async () => {
  const { svc, credentials } = await world();
  await code(login(svc, 'Wrong-Password-1'));
  await login(svc, PW);
  assert.equal(credentials.failedAttempts, 0);
});

test('login: suspended/disabled admin is refused only with the correct password', async () => {
  for (const status of ['suspended', 'disabled', 'invited']) {
    const { svc } = await world({ admin: { status } });
    assert.equal(await code(login(svc, PW)), '403:ACCOUNT_DISABLED');
    assert.equal(await code(login(svc, 'Wrong-Password-1')), '401:INVALID_CREDENTIALS', 'status not leaked');
  }
});

test('logout revokes all tokens and is audited', async () => {
  const { svc, revoked, log } = await world();
  await svc.logout('adm_1');
  assert.deepEqual(revoked, ['adm_1']);
  assert.deepEqual(log, ['logout']);
});
