const crypto = require('node:crypto');
const { promisify } = require('node:util');

const scrypt = promisify(crypto.scrypt);
const MIN_LENGTH = 12;
const MAX_LENGTH = 128; // bounds scrypt input; also enforced at the API boundary

// Cost parameters are stored with every hash so they can be raised later without invalidating old hashes.
const DEFAULT_PARAMS = { N: 2 ** 15, r: 8, p: 1, keylen: 64 };
const derive = (password, salt, { N, r, p, keylen }) =>
  scrypt(password, salt, keylen, { N, r, p, maxmem: 128 * N * r * 2 });

async function hash(password, params = DEFAULT_PARAMS) {
  const salt = crypto.randomBytes(16);
  const key = await derive(password, salt, params);
  return { algo: 'scrypt', hash: key.toString('base64'), salt: salt.toString('base64'), params };
}

// Constant-time compare. Never throws on malformed stored data: that is just "no match".
async function verify(password, record) {
  try {
    const expected = Buffer.from(record.hash, 'base64');
    const actual = await derive(password, Buffer.from(record.salt, 'base64'), record.params);
    return actual.length === expected.length && crypto.timingSafeEqual(actual, expected);
  } catch {
    return false;
  }
}

// Returns a reason string, or null when acceptable. `context` = values the password must not contain.
function policyViolation(password, context = []) {
  if (typeof password !== 'string' || password.length < MIN_LENGTH) return `at least ${MIN_LENGTH} characters`;
  if (password.length > MAX_LENGTH) return `at most ${MAX_LENGTH} characters`;
  if (!/[a-z]/.test(password) || !/[A-Z]/.test(password) || !/\d/.test(password)) return 'upper, lower case and a digit';
  const lower = password.toLowerCase();
  if (context.some((c) => c && c.length >= 3 && lower.includes(c.toLowerCase()))) return 'must not contain your email or name';
  return null;
}

module.exports = { hash, verify, policyViolation, MAX_LENGTH };
