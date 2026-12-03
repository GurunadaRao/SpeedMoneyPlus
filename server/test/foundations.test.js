// Phase 2 foundations (no emulator): PII encryption, permissions, DTO allow-lists, redaction, FSM, versioned updates.
process.env.NODE_ENV = 'test';
const test = require('node:test');
const assert = require('node:assert');
const crypto = require('node:crypto');
const { execFileSync } = require('node:child_process');
const path = require('node:path');

const { createPii } = require('../src/security/pii');
const { permissionsOf, can, requirePermission, ALL, ADMIN_ROLES } = require('../src/security/permissions');
const { dto } = require('../src/security/dto');
const { redact, redactString } = require('../src/security/redact');
const { defineFsm } = require('../src/lib/fsm');
const { bump } = require('../src/lib/versioned');
const { parseKey, hashBody } = require('../src/lib/idempotency');

const key = () => crypto.randomBytes(32);
const AADHAAR = '234123412346';

// ---------- PII encryption ----------
test('pii: round trip, fresh ciphertext each time, no plaintext in the token', () => {
  const pii = createPii({ keys: { 1: key() }, activeVersion: 1 });
  const a = pii.encrypt(AADHAAR, 'loan_pii/ln_1#aadhaar');
  const b = pii.encrypt(AADHAAR, 'loan_pii/ln_1#aadhaar');
  assert.notEqual(a, b);
  assert.equal(pii.decrypt(a, 'loan_pii/ln_1#aadhaar'), AADHAAR);
  assert.ok(!a.includes(AADHAAR) && !Buffer.from(a.split(':')[3], 'base64url').includes(AADHAAR));
  assert.match(a, /^pii1:1:/);
});

test('pii: ciphertext is bound to its record and field (context)', () => {
  const pii = createPii({ keys: { 1: key() }, activeVersion: 1 });
  const t = pii.encrypt(AADHAAR, 'loan_pii/ln_1#aadhaar');
  assert.throws(() => pii.decrypt(t, 'loan_pii/ln_2#aadhaar'), { code: 'PII_DECRYPT_FAILED' });
  assert.throws(() => pii.decrypt(t, 'loan_pii/ln_1#pan'), { code: 'PII_DECRYPT_FAILED' });
});

test('pii: tampering, truncation, junk and wrong key all fail with the same detail-free error', () => {
  const pii = createPii({ keys: { 1: key() }, activeVersion: 1 });
  const ctx = 'c';
  const t = pii.encrypt('ABCDE1234F', ctx);
  const [p, v, w, body] = t.split(':');
  const flip = (s) => `${s.slice(0, -2)}${s.slice(-2) === 'AA' ? 'BB' : 'AA'}`;
  const bad = [`${p}:${v}:${w}:${flip(body)}`, `${p}:${v}:${flip(w)}:${body}`, `${p}:${v}:${w}`, `${p}:${v}:${w}:${body}:x`, 'garbage', '', null, undefined,
    `${p}:9:${w}:${body}`, `pii2:${v}:${w}:${body}`];
  for (const x of bad) assert.throws(() => pii.decrypt(x, ctx), { code: 'PII_DECRYPT_FAILED', status: 500 }, String(x));
  const other = createPii({ keys: { 1: key() }, activeVersion: 1 });
  assert.throws(() => other.decrypt(t, ctx), { code: 'PII_DECRYPT_FAILED' });
});

test('pii: rotation re-encrypts under the new active key; old records stay readable until rotated', () => {
  const k1 = key(); const k2 = key();
  const old = createPii({ keys: { 1: k1 }, activeVersion: 1 });
  const rolled = createPii({ keys: { 1: k1, 2: k2 }, activeVersion: 2 });
  const t1 = old.encrypt(AADHAAR, 'ctx');
  assert.equal(rolled.decrypt(t1, 'ctx'), AADHAAR);
  const t2 = rolled.rotate(t1, 'ctx');
  assert.equal(rolled.keyVersionOf(t1), 1);
  assert.equal(rolled.keyVersionOf(t2), 2);
  assert.equal(rolled.decrypt(t2, 'ctx'), AADHAAR);
  const onlyNew = createPii({ keys: { 2: k2 }, activeVersion: 2 });
  assert.equal(onlyNew.decrypt(t2, 'ctx'), AADHAAR); // key 1 can be retired once nothing uses it
  assert.throws(() => onlyNew.decrypt(t1, 'ctx'), { code: 'PII_DECRYPT_FAILED' });
});

test('pii: rejects empty or non-string input', () => {
  const pii = createPii({ keys: { 1: key() }, activeVersion: 1 });
  for (const bad of ['', null, 123, undefined]) assert.throws(() => pii.encrypt(bad, 'c'), TypeError);
  assert.throws(() => pii.encrypt('x', ''), TypeError);
});

test('config: PII keys are validated, and required in production', () => {
  const run = (env) => {
    try {
      execFileSync(process.execPath, ['-e', "require('./src/config')"], { cwd: path.join(__dirname, '..'), env: { PATH: process.env.PATH, ...env }, stdio: 'pipe' });
      return 'ok';
    } catch (e) { return String(e.stderr); }
  };
  const good = JSON.stringify({ 1: key().toString('base64') });
  assert.equal(run({ NODE_ENV: 'development' }), 'ok'); // dev without a key still boots
  const otherProd = { FILE_STORE: 'firebase', FIREBASE_STORAGE_BUCKET: 'b.appspot.com', PAYMENT_GATEWAY: 'razorpay', RAZORPAY_KEY_ID: 'k', RAZORPAY_KEY_SECRET: 's'.repeat(20), RAZORPAY_WEBHOOK_SECRET: 'w'.repeat(20), DOC_STORE: 'cloudinary', CLOUDINARY_URL: 'cloudinary://key:secret@demo', DOC_SIGNING_SECRET: 'd'.repeat(40) };
  assert.equal(run({ NODE_ENV: 'production', PII_KEYS: good, PII_ACTIVE_KEY: '1', ...otherProd }), 'ok');
  assert.match(run({ NODE_ENV: 'production' }), /required in production/);
  assert.match(run({ PII_KEYS: 'not json' }), /valid JSON/);
  assert.match(run({ PII_KEYS: JSON.stringify({ 1: 'c2hvcnQ=' }), PII_ACTIVE_KEY: '1' }), /32-byte/);
  assert.match(run({ PII_KEYS: good, PII_ACTIVE_KEY: '2' }), /not present/);
});

// ---------- permissions ----------
const adminOf = (adminRole) => ({ role: 'admin', adminRole });

test('permissions: matrix per role (deny by default)', () => {
  assert.ok(can(adminOf('super_admin'), 'loans.disburse'));
  assert.ok(can(adminOf('admin'), 'charges.write') && can(adminOf('admin'), 'loans.disburse'));
  assert.ok(can(adminOf('underwriter'), 'loans.decide') && can(adminOf('underwriter'), 'pii.read'));
  assert.ok(!can(adminOf('underwriter'), 'products.write') && !can(adminOf('underwriter'), 'loans.disburse') && !can(adminOf('underwriter'), 'charges.write'));
  assert.ok(can(adminOf('support'), 'loans.read'));
  assert.ok(!can(adminOf('support'), 'pii.read') && !can(adminOf('support'), 'loans.decide') && !can(adminOf('support'), 'profile_edits.review'));
  assert.deepEqual(permissionsOf({ role: 'agent' }), ['agent.collect']);
  for (const u of [{ role: 'customer' }, { role: 'admin' }, { role: 'admin', adminRole: 'hacker' }, { role: 'admin', adminRole: '__proto__' }, {}, null, undefined]) {
    assert.deepEqual(permissionsOf(u), [], JSON.stringify(u));
  }
  assert.ok(!ADMIN_ROLES.super_admin.includes('agent.collect'), 'admins do not collect cash as agents');
  for (const perms of Object.values(ADMIN_ROLES)) for (const p of perms) assert.ok(ALL.includes(p), `${p} is a known permission`);
});

test('requirePermission: allows, forbids, needs all listed, and rejects typos at definition time', () => {
  const run = (mw, user) => { let r; mw({ user }, null, (e) => { r = e; }); return r; };
  assert.equal(run(requirePermission('loans.read'), adminOf('support')), undefined);
  assert.equal(run(requirePermission('loans.disburse'), adminOf('support')).status, 403);
  assert.equal(run(requirePermission('loans.read', 'pii.read'), adminOf('support')).status, 403);
  assert.equal(run(requirePermission('loans.read'), { role: 'customer' }).code, 'FORBIDDEN');
  assert.equal(run(requirePermission('loans.read'), undefined).status, 403);
  assert.throws(() => requirePermission('loans.reed'), /unknown permission/);
  assert.throws(() => requirePermission(), /unknown permission/);
});

// ---------- DTO allow-lists ----------
test('dto: only listed fields leave; nested objects and arrays need their own lists', () => {
  const loanDto = dto({ loanId: true, status: true, createdAt: true, nominee: { name: true }, items: [{ n: true }] });
  const stamp = { toDate: () => new Date('2026-12-01T00:00:00Z') };
  const out = loanDto({
    loanId: 'ln_1', status: 'ACTIVE', createdAt: stamp, uid: 'u1', aadhaar: AADHAAR,
    nominee: { name: 'Rahul', phone: '+919876501234', secret: 'x' }, items: [{ n: 1, internal: 'y' }, { n: 2 }],
  });
  assert.deepEqual(out, { loanId: 'ln_1', status: 'ACTIVE', createdAt: '2026-12-01T00:00:00.000Z', nominee: { name: 'Rahul' }, items: [{ n: 1 }, { n: 2 }] });
  assert.ok(!JSON.stringify(out).includes(AADHAAR));
  assert.deepEqual(loanDto({ loanId: 'a' }), { loanId: 'a' }); // absent fields stay absent
  assert.equal(dto({ nominee: { name: true } })({ nominee: null }).nominee, null);
  assert.deepEqual(dto({ items: [{ n: true }] })({ items: 'oops' }), { items: [] });
  assert.throws(() => dto({ nominee: true })({ nominee: { name: 'x', phone: 'y' } }), /explicit allow-list/);
  assert.deepEqual(dto({ tags: [true] })({ tags: ['a', 'b'] }), { tags: ['a', 'b'] });
});

// ---------- redaction ----------
test('redact: sensitive keys and PII-shaped values never survive', () => {
  const out = redact({
    step: 'bank', aadhaarNumber: AADHAAR, panNumber: 'ABCDE1234F', password: 'p', idToken: 't', accountNumber: '50100123456789',
    note: `customer ${AADHAAR} and ABCDE1234F called`, nested: { otp: '123456', ok: 'fine', list: [{ Authorization: 'Bearer x' }] }, at: new Date(0),
  });
  const s = JSON.stringify(out);
  for (const leak of [AADHAAR, 'ABCDE1234F', '50100123456789', '123456', 'Bearer x']) assert.ok(!s.includes(leak), `leaked ${leak}`);
  assert.equal(out.step, 'bank');
  assert.equal(out.nested.ok, 'fine');
  assert.ok(out.at instanceof Date);
  assert.equal(redactString(`id ${AADHAAR}`), 'id [REDACTED]');
  assert.equal(redactString('ordinary text, ₹50,000'), 'ordinary text, ₹50,000');
});

// ---------- FSM + versioned updates ----------
test('fsm: legal transitions, illegal ones, terminal states, prototype keys', () => {
  const fsm = defineFsm({ A: { go: 'B', stop: 'C' }, B: { done: 'C' }, C: {} });
  assert.equal(fsm.assert('A', 'go'), 'B');
  assert.equal(fsm.next('B', 'go'), null);
  assert.throws(() => fsm.assert('B', 'go'), { status: 409, code: 'ILLEGAL_TRANSITION' });
  assert.ok(fsm.isTerminal('C') && fsm.isTerminal('UNKNOWN') && !fsm.isTerminal('A'));
  for (const evt of ['constructor', '__proto__', 'toString']) assert.equal(fsm.next('A', evt), null, evt);
  for (const st of ['constructor', '__proto__']) assert.equal(fsm.next(st, 'go'), null, st);
});

test('versioned bump: increments, rejects stale versions, patch cannot override version', () => {
  const calls = [];
  const tx = { update: (ref, data) => calls.push({ ref, data }) };
  const now = new Date(5);
  assert.equal(bump(tx, 'ref', { version: 4 }, { status: 'X', version: 999, updatedAt: 'evil' }, { expectedVersion: 4, now }), 5);
  assert.deepEqual(calls[0].data, { status: 'X', version: 5, updatedAt: now });
  assert.equal(bump(tx, 'ref', { version: 1 }, {}), 2); // expectedVersion is optional
  assert.throws(() => bump(tx, 'ref', { version: 4 }, {}, { expectedVersion: 3 }), { status: 409, code: 'VERSION_CONFLICT' });
  assert.equal(calls.length, 2, 'a rejected bump writes nothing');
});

// ---------- idempotency helpers (pure parts) ----------
test('idempotency: key format and stable body hash', () => {
  const req = (v) => ({ get: () => v });
  assert.equal(parseKey(req(undefined)), null);
  assert.equal(parseKey(req('abcd1234-OK_')), 'abcd1234-OK_');
  assert.throws(() => parseKey(req(undefined), { required: true }), { code: 'IDEMPOTENCY_KEY_REQUIRED' });
  for (const bad of ['short', 'has space 12345', 'x'.repeat(101), 'a/b/c/d/e/f/g/h']) assert.throws(() => parseKey(req(bad)), { code: 'INVALID_IDEMPOTENCY_KEY' }, bad);
  assert.equal(hashBody({ a: 1, b: { c: [1, 2], d: null } }), hashBody({ b: { d: null, c: [1, 2] }, a: 1 }), 'key order does not matter');
  assert.notEqual(hashBody({ amount: 1000 }), hashBody({ amount: 1001 }));
  assert.equal(hashBody(undefined), hashBody({}));
});
