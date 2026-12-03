// The error handler must never leak a raw Firestore/gRPC code, and must tell clients to retry transient contention.
process.env.NODE_ENV = 'test';
const test = require('node:test');
const assert = require('node:assert');
const { errorHandler } = require('../src/middleware/errorHandler');

const run = (err) => {
  const out = { headers: {} };
  const res = { set(k, v) { out.headers[k] = v; return this; }, status(s) { out.status = s; return this; }, json(b) { out.body = b; return this; } };
  const log = console.error; console.error = (...a) => { out.logged = a.join(' '); };
  try { errorHandler(err, {}, res, () => {}); } finally { console.error = log; }
  return out;
};

test('transient Firestore errors become 503 BUSY with Retry-After', () => {
  for (const code of [4, 10, 14]) {
    const r = run(Object.assign(new Error(`${code} lock timeout`), { code }));
    assert.deepEqual([r.status, r.body.error.code, r.headers['Retry-After']], [503, 'BUSY', '2']);
  }
});

test('other numeric (gRPC) codes are logged and returned as INTERNAL, never as the number', () => {
  const r = run(Object.assign(new Error('13 INTERNAL: failed for aadhaar 234123412346'), { code: 13 }));
  assert.equal(r.status, 500);
  assert.equal(r.body.error.code, 'INTERNAL');
  assert.ok(!JSON.stringify(r.body).includes('234123412346'));
  assert.ok(r.logged && !r.logged.includes('234123412346'), 'logged, with identifiers redacted');
});

test('application errors are unchanged', () => {
  const r = run(Object.assign(new Error('x'), { status: 409, code: 'VERSION_CONFLICT' }));
  assert.deepEqual([r.status, r.body.error.code], [409, 'VERSION_CONFLICT']);
});
