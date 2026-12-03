// Idempotency for state-changing POSTs. Use inside a Firestore transaction:
//   const idem = await begin(tx, uid, key, req.body);  // BEFORE any write
//   if (idem.replay !== undefined) return idem.replay;
//   ... do the work ...
//   finish(tx, idem, uid, response);
// Same key + same body → the stored response. Same key + different body → 422 (a client bug or an attack).
const crypto = require('node:crypto');
const { db } = require('../config/firebase');
const { AppError } = require('../errors');

const KEY = /^[A-Za-z0-9_-]{8,100}$/;

function parseKey(req, { required = false } = {}) {
  const k = req.get('idempotency-key');
  if (k === undefined) {
    if (required) throw new AppError(400, 'IDEMPOTENCY_KEY_REQUIRED');
    return null;
  }
  if (!KEY.test(k)) throw new AppError(400, 'INVALID_IDEMPOTENCY_KEY');
  return k;
}

const stable = (v) =>
  v && typeof v === 'object'
    ? Array.isArray(v)
      ? `[${v.map(stable).join(',')}]`
      : `{${Object.keys(v).sort().map((k) => `${JSON.stringify(k)}:${stable(v[k])}`).join(',')}}`
    : JSON.stringify(v ?? null);

const sha = (s) => crypto.createHash('sha256').update(s).digest('hex');
const hashBody = (body) => sha(stable(body ?? {}));
// Hashed id: unambiguous for any scope/key pair (no "a_b"+"c" vs "a"+"b_c" collisions).
const refFor = (scope, key) => db().doc(`idempotency/${sha(`${scope}\n${key}`)}`);

async function begin(tx, scope, key, body) {
  if (!key) return { ref: null };
  const ref = refFor(scope, key);
  const requestHash = hashBody(body);
  const snap = await tx.get(ref);
  if (!snap.exists) return { ref, requestHash };
  const d = snap.data();
  if (d.requestHash !== requestHash) throw new AppError(422, 'IDEMPOTENCY_KEY_REUSED');
  return { ref, requestHash, replay: d.response };
}

// For handlers that validate BEFORE opening their transaction: a retry of a request that already succeeded must get the
// stored response back instead of tripping those state checks. Returns the stored response, or undefined.
async function peek(scope, key, body) {
  if (!key) return undefined;
  const snap = await refFor(scope, key).get();
  if (!snap.exists) return undefined;
  if (snap.data().requestHash !== hashBody(body)) throw new AppError(422, 'IDEMPOTENCY_KEY_REUSED');
  return snap.data().response;
}

function finish(tx, idem, scope, response, now = new Date()) {
  if (!idem.ref) return;
  tx.set(idem.ref, { uid: scope, response, requestHash: idem.requestHash, createdAt: now, expiresAt: new Date(now.getTime() + 864e5) });
}

module.exports = { parseKey, begin, peek, finish, hashBody };
