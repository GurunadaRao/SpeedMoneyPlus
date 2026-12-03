// verifyCustomerAuth. Unit-level on purpose: the Firebase emulator ALWAYS checks revocation, so only a test that
// inspects the verifyIdToken call can prove production behaviour (checkRevoked must be passed explicitly).
const test = require('node:test');
const assert = require('node:assert');

// Stub Firebase BEFORE the middleware is loaded (it captures `auth` at require time).
const firebase = require('../src/config/firebase');
const calls = [];
let verifyImpl;
firebase.auth = () => ({
  verifyIdToken: async (token, checkRevoked) => {
    calls.push({ token, checkRevoked });
    return verifyImpl(token);
  },
});
const { verifyCustomerAuth } = require('../src/middleware/auth');

async function run(authorization) {
  const req = { headers: authorization === undefined ? {} : { authorization } };
  let error;
  await verifyCustomerAuth(req, {}, (e) => { error = e; });
  return { req, error };
}

test.beforeEach(() => { calls.length = 0; });

test('a valid customer token passes, and revocation is checked', async () => {
  verifyImpl = async () => ({ uid: 'u1', role: 'customer' });
  const { req, error } = await run('Bearer good');
  assert.equal(error, undefined);
  assert.deepEqual(req.user, { uid: 'u1', role: 'customer' });
  assert.deepEqual(calls, [{ token: 'good', checkRevoked: true }]); // the whole point of the fix
});

test('a token with NO role claim is not a customer (was accepted before)', async () => {
  verifyImpl = async () => ({ uid: 'legacy' });
  const { error } = await run('Bearer norole');
  assert.equal(error.status, 403);
  assert.equal(error.code, 'FORBIDDEN');
});

test('admin and agent tokens are rejected on customer endpoints', async () => {
  for (const role of ['admin', 'agent', 'superuser', '']) {
    verifyImpl = async () => ({ uid: 'x', role });
    const { error } = await run('Bearer t');
    assert.equal(error.status, 403, `role "${role}"`);
  }
});

test('a revoked, disabled, deleted or expired token is a 401', async () => {
  for (const code of ['auth/id-token-revoked', 'auth/user-disabled', 'auth/user-not-found', 'auth/id-token-expired']) {
    verifyImpl = async () => { throw Object.assign(new Error('nope'), { code }); };
    const { error } = await run('Bearer t');
    assert.equal(error.status, 401, code);
    assert.equal(error.code, 'UNAUTHENTICATED', code);
  }
});

test('a missing or malformed Authorization header never reaches Firebase', async () => {
  for (const header of [undefined, '', 'Basic abc', 'Bearer', 'bearer lower']) {
    const { error } = await run(header);
    assert.equal(error.status, 401, String(header));
  }
  assert.equal(calls.length, 0);
});
