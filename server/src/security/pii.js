// Envelope encryption for sensitive values (Aadhaar, PAN, bank account…).
//   token = pii1:<masterKeyVersion>:<wrappedDataKey>:<ciphertext>   (base64url parts, each iv|tag|data)
// A fresh random data key encrypts each value (AES-256-GCM); the master key (from env, versioned) wraps the
// data key. `context` (e.g. "loan_pii/ln_1#aadhaar") is bound in as AAD, so a ciphertext copied to another
// record or field fails to decrypt. Rotation: add a new key version, make it active, re-encrypt with rotate().
const crypto = require('node:crypto');
const { AppError } = require('../errors');

const PREFIX = 'pii1';
const b64 = (b) => b.toString('base64url');

function seal(key, data, context) {
  const iv = crypto.randomBytes(12);
  const c = crypto.createCipheriv('aes-256-gcm', key, iv);
  c.setAAD(Buffer.from(context));
  const ct = Buffer.concat([c.update(data), c.final()]);
  return Buffer.concat([iv, c.getAuthTag(), ct]);
}

function open(key, buf, context) {
  const d = crypto.createDecipheriv('aes-256-gcm', key, buf.subarray(0, 12));
  d.setAAD(Buffer.from(context));
  d.setAuthTag(buf.subarray(12, 28));
  return Buffer.concat([d.update(buf.subarray(28)), d.final()]);
}

// keys: { [version:number]: Buffer(32) }
function createPii({ keys, activeVersion }) {
  const master = (v) => {
    if (!keys[v]) throw new Error(`PII master key v${v} is not configured`);
    return keys[v];
  };

  function encrypt(plain, context) {
    if (typeof plain !== 'string' || !plain || !context) throw new TypeError('encrypt needs a non-empty string and a context');
    const dataKey = crypto.randomBytes(32);
    return [PREFIX, activeVersion, b64(seal(master(activeVersion), dataKey, context)), b64(seal(dataKey, Buffer.from(plain, 'utf8'), context))].join(':');
  }

  function decrypt(token, context) {
    try {
      const [prefix, version, wrapped, body, extra] = String(token).split(':');
      if (prefix !== PREFIX || extra !== undefined || !body) throw new Error('format');
      const dataKey = open(master(Number(version)), Buffer.from(wrapped, 'base64url'), context);
      return open(dataKey, Buffer.from(body, 'base64url'), context).toString('utf8');
    } catch {
      throw new AppError(500, 'PII_DECRYPT_FAILED'); // deliberately detail-free: no oracle for tampering vs wrong key
    }
  }

  const keyVersionOf = (token) => Number(String(token).split(':')[1]);
  const rotate = (token, context) => encrypt(decrypt(token, context), context);

  return { encrypt, decrypt, rotate, keyVersionOf, activeVersion };
}

let instance;
// Built lazily from config so a dev machine without a key can still run everything that does not touch PII.
function getPii() {
  if (!instance) {
    const { pii } = require('../config');
    if (!pii.activeVersion) throw new Error('PII_KEYS / PII_ACTIVE_KEY are not configured');
    instance = createPii(pii);
  }
  return instance;
}

module.exports = { createPii, getPii };
