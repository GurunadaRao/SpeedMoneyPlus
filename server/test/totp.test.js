// TOTP primitives against the RFC 6238 test vectors (secret "12345678901234567890", SHA-1, last 6 digits).
const test = require('node:test');
const assert = require('node:assert');
const totp = require('../src/admin/auth/totp');

const SECRET = totp.base32Encode(Buffer.from('12345678901234567890'));

test('base32 round-trips and matches the RFC secret', () => {
  assert.equal(SECRET, 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ');
  assert.equal(totp.base32Decode(SECRET).toString(), '12345678901234567890');
  for (const n of [1, 5, 20, 33]) { const b = require('node:crypto').randomBytes(n); assert.ok(totp.base32Decode(totp.base32Encode(b)).equals(b)); }
  assert.throws(() => totp.base32Decode('not*base32'), RangeError);
});

test('RFC 6238 vectors', () => {
  assert.equal(totp.codeFor(SECRET, totp.stepAt(59_000)), '287082');
  assert.equal(totp.codeFor(SECRET, totp.stepAt(1_111_111_109_000)), '081804');
  assert.equal(totp.codeFor(SECRET, totp.stepAt(1_234_567_890_000)), '005924');
});

test('verify: clock drift window, replay guard, bad input', () => {
  const t = 1_700_000_000_000;
  const step = totp.stepAt(t);
  const code = (s) => totp.codeFor(SECRET, s);
  assert.equal(totp.verify(SECRET, code(step), t), step);
  assert.equal(totp.verify(SECRET, code(step - 1), t), step - 1, 'one step late');
  assert.equal(totp.verify(SECRET, code(step + 1), t), step + 1, 'one step early');
  assert.equal(totp.verify(SECRET, code(step - 2), t), null, 'too old');
  assert.equal(totp.verify(SECRET, code(step), t, { afterStep: step }), null, 'a used step cannot be replayed');
  for (const bad of ['12345', '1234567', 'abcdef', '', null, undefined]) assert.equal(totp.verify(SECRET, bad, t), null);
});

test('otpauth URI carries what authenticator apps need', () => {
  const uri = totp.otpauthUri({ secret: SECRET, account: 'asha@speedmoney.in', issuer: 'SpeedMoney Admin' });
  assert.match(uri, /^otpauth:\/\/totp\/SpeedMoney%20Admin:asha%40speedmoney\.in\?secret=GEZD/);
  assert.match(uri, /digits=6&period=30$/);
});
