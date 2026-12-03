// Phase 2 pieces that need the emulators: idempotency replay, agent auth, permission wiring on admin routes.
// Run via: npm run test:emu
process.env.NODE_ENV = 'test';
const test = require('node:test');
const assert = require('node:assert');

const EMU = process.env.FIRESTORE_EMULATOR_HOST && process.env.FIREBASE_AUTH_EMULATOR_HOST;

test('foundations (emulator)', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const app = require('../../src/app');
  const { auth, db } = require('../../src/config/firebase');
  const idem = require('../../src/lib/idempotency');
  const { verifyAgentAuth } = require('../../src/middleware/auth');
  const adminRepo = require('../../src/admin/admin.repository');
  const hasher = require('../../src/lib/passwordHasher');

  const server = app.listen(0);
  t.after(() => server.close());
  const base = `http://127.0.0.1:${server.address().port}`;
  const api = async (method, path, { token, body } = {}) => {
    const r = await fetch(base + path, {
      method,
      headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
      body: body ? JSON.stringify(body) : undefined,
    });
    return { status: r.status, body: await r.json().catch(() => ({})) };
  };
  const signIn = async (customToken) => {
    const r = await fetch(
      `http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}/identitytoolkit.googleapis.com/v1/accounts:signInWithCustomToken?key=fake`,
      { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ token: customToken, returnSecureToken: true }) },
    );
    return (await r.json()).idToken;
  };

  await t.test('idempotency: replay returns the stored response, a different body is rejected, no key means no record', async () => {
    const work = (key, body, scope = 'user_a') => db().runTransaction(async (tx) => {
      const i = await idem.begin(tx, scope, key, body);
      if (i.replay !== undefined) return { ...i.replay, replayed: true };
      const response = { done: Math.random() };
      idem.finish(tx, i, scope, response);
      return response;
    });
    const first = await work('key-12345678', { amount: 100 });
    assert.equal((await work('key-12345678', { amount: 100 })).done, first.done);
    assert.equal((await work('key-12345678', { amount: 100 })).replayed, true);
    await assert.rejects(work('key-12345678', { amount: 101 }), { status: 422, code: 'IDEMPOTENCY_KEY_REUSED' });
    const other = await work('key-12345678', { amount: 101 }, 'user_b'); // same key, different caller: independent
    assert.notEqual(other.done, first.done);
    const none = await work(null, { amount: 1 });
    assert.equal(none.replayed, undefined);
    const stored = (await db().collection('idempotency').get()).docs.map((d) => d.data());
    assert.ok(stored.every((d) => d.requestHash && d.expiresAt), 'records carry a body hash and a TTL field');
  });

  await t.test('agent auth: only an active agent with the agent claim passes', async () => {
    const mint = async (uid, role) => signIn(await auth().createCustomToken(uid, role ? { role } : {}));
    const call = async (token) => {
      const req = { headers: { authorization: `Bearer ${token}` } };
      const err = await new Promise((resolve) => verifyAgentAuth(req, null, resolve));
      return { err, req };
    };
    const now = new Date();
    await db().doc('agents/agt_ok').set({ agentId: 'agt_ok', name: 'Suresh', status: 'active', createdAt: now, updatedAt: now });
    await db().doc('agents/agt_off').set({ agentId: 'agt_off', name: 'Old', status: 'suspended', createdAt: now, updatedAt: now });

    const ok = await call(await mint('agt_ok', 'agent'));
    assert.equal(ok.err, undefined);
    assert.deepEqual(ok.req.user, { uid: 'agt_ok', role: 'agent' });
    assert.equal((await call(await mint('agt_off', 'agent'))).err.status, 401, 'suspended agent');
    assert.equal((await call(await mint('agt_ghost', 'agent'))).err.status, 401, 'no agents/{uid} record');
    assert.equal((await call(await mint('cust_1', 'customer'))).err.status, 403, 'wrong role claim');
    assert.equal((await call(await mint('adm_x', 'admin'))).err.status, 403, 'an admin token is not an agent');
    assert.equal((await call('not-a-token')).err.status, 401);
    const noHeader = await new Promise((resolve) => verifyAgentAuth({ headers: {} }, null, resolve));
    assert.equal(noHeader.status, 401);
  });

  await t.test('admin routes: permission is enforced per role (support is read-only)', async () => {
    const login = async (role, email) => {
      await adminRepo.create({ email, name: role, role, passwordRecord: await hasher.hash('Perm-Test-Pass-1') });
      const r = await api('POST', '/api/admin/auth/login', { body: { email, password: 'Perm-Test-Pass-1' } });
      assert.equal(r.status, 200, JSON.stringify(r.body));
      return signIn(r.body.customToken);
    };
    const support = await login('support', 'perm-support@speedmoney.in');
    const underwriter = await login('underwriter', 'perm-uw@speedmoney.in');
    const denied = await api('GET', '/api/admin/profile-edit-requests', { token: support });
    assert.equal(denied.status, 403);
    assert.equal(denied.body.error.code, 'FORBIDDEN');
    assert.equal((await api('POST', '/api/admin/profile-edit-requests/x/approve', { token: support, body: {} })).status, 403);
    assert.equal((await api('GET', '/api/admin/profile-edit-requests', { token: underwriter })).status, 200);
    assert.equal((await api('GET', '/api/admin/profile-edit-requests')).status, 401, 'no token');
  });
});
