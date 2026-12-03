const test = require('node:test');
const assert = require('node:assert');
const app = require('../src/app');

test('routing smoke (no Firebase calls)', async (t) => {
  const server = app.listen(0);
  t.after(() => server.close());
  const base = `http://127.0.0.1:${server.address().port}`;
  const post = (path, body) =>
    fetch(`${base}${path}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) });

  assert.equal((await fetch(`${base}/health`)).status, 200);
  assert.equal((await fetch(`${base}/api/profile`)).status, 401); // auth guard
  assert.equal((await fetch(`${base}/api/onboarding/state`)).status, 401);
  assert.equal((await fetch(`${base}/nope`)).status, 404);

  // Cloud Scheduler endpoint: off without a secret, then secret-gated
  const job = (name, secret) => fetch(`${base}/internal/jobs/${name}`, { method: 'POST', headers: secret ? { 'X-Job-Secret': secret } : {} });
  const config = require('../src/config');
  assert.equal((await job('expireGrants', 'x'.repeat(32))).status, 404); // JOBS_SECRET unset
  config.jobsSecret = 's'.repeat(32);
  t.after(() => { config.jobsSecret = undefined; });
  assert.equal((await job('expireGrants')).status, 401);
  assert.equal((await job('expireGrants', 'wrong')).status, 401);
  assert.equal((await job('nope', 's'.repeat(32))).status, 404);

  // Validation happens before any Firestore/MSG91 call
  assert.equal((await post('/api/auth/phone/start', { phone: '12345' })).status, 400);
  assert.equal((await post('/api/auth/phone/verify', { proofId: 'x', otp: '1' })).status, 400);
  assert.equal((await post('/api/auth/register', {})).status, 400);
});
