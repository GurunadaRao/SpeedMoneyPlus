// RFC 6238 time-based one-time passwords (HMAC-SHA1, 30 s steps, 6 digits), the format every authenticator app reads.
// Pure: no I/O. Importers: twofactor.service.js and the unit tests.
const crypto = require('node:crypto');

const B32 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
const STEP_SECONDS = 30;

function base32Encode(buf) {
  let bits = 0; let value = 0; let out = '';
  for (const byte of buf) {
    value = (value << 8) | byte; bits += 8;
    while (bits >= 5) { out += B32[(value >>> (bits - 5)) & 31]; bits -= 5; }
  }
  if (bits > 0) out += B32[(value << (5 - bits)) & 31];
  return out;
}

function base32Decode(str) {
  let bits = 0; let value = 0; const out = [];
  for (const ch of str.replace(/=+$/, '').toUpperCase()) {
    const i = B32.indexOf(ch);
    if (i < 0) throw new RangeError('invalid base32');
    value = (value << 5) | i; bits += 5;
    if (bits >= 8) { out.push((value >>> (bits - 8)) & 255); bits -= 8; }
  }
  return Buffer.from(out);
}

const newSecret = () => base32Encode(crypto.randomBytes(20));
const stepAt = (nowMs) => Math.floor(nowMs / 1000 / STEP_SECONDS);

function codeFor(secretB32, step) {
  const counter = Buffer.alloc(8);
  counter.writeBigUInt64BE(BigInt(step));
  const h = crypto.createHmac('sha1', base32Decode(secretB32)).update(counter).digest();
  const o = h[h.length - 1] & 15;
  const n = ((h[o] & 127) << 24) | (h[o + 1] << 16) | (h[o + 2] << 8) | h[o + 3];
  return String(n % 1_000_000).padStart(6, '0');
}

// The step whose code matches `token` (±`window` steps for clock drift), or null. `afterStep` rejects replays of a used code.
function verify(secretB32, token, nowMs = Date.now(), { window = 1, afterStep = -1 } = {}) {
  if (!/^\d{6}$/.test(String(token))) return null;
  const now = stepAt(nowMs);
  for (let s = now - window; s <= now + window; s++) {
    if (s <= afterStep) continue;
    const a = Buffer.from(codeFor(secretB32, s));
    if (crypto.timingSafeEqual(a, Buffer.from(String(token)))) return s;
  }
  return null;
}

const otpauthUri = ({ secret, account, issuer }) =>
  `otpauth://totp/${encodeURIComponent(issuer)}:${encodeURIComponent(account)}?secret=${secret}&issuer=${encodeURIComponent(issuer)}&algorithm=SHA1&digits=6&period=${STEP_SECONDS}`;

module.exports = { base32Encode, base32Decode, newSecret, codeFor, stepAt, verify, otpauthUri };
