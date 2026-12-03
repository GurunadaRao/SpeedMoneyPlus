// The customer's lending profile: the single-open-loan lock plus rejection/cool-down counters.
//   lending_profiles/{uid} = { uid, activeLoanId|null, rejectionCount, cooldownUntil|null, version, updatedAt }
// Read it with `read(tx, uid)` BEFORE any write in the transaction, then write with lock()/release().
const { db } = require('../config/firebase');
const config = require('../config');
const { inDays } = require('../lib/ttl');

const ref = (uid) => db().doc(`lending_profiles/${uid}`);

async function read(tx, uid) {
  const s = await tx.get(ref(uid));
  return s.exists ? s.data() : { uid, activeLoanId: null, rejectionCount: 0, cooldownUntil: null, version: 0 };
}

const save = (tx, cur, patch, now) => tx.set(ref(cur.uid), { ...cur, ...patch, version: (cur.version || 0) + 1, updatedAt: now });

const lock = (tx, cur, loanId, now) => save(tx, cur, { activeLoanId: loanId }, now);

// A rejection counts against the customer and starts the cool-down; cancel/close just free the lock.
function release(tx, cur, { rejected = false, now }) {
  save(tx, cur, {
    activeLoanId: null,
    ...(rejected ? { rejectionCount: (cur.rejectionCount || 0) + 1, cooldownUntil: inDays(config.policy.reapplyCooldownDays, now) } : {}),
  }, now);
}

const reset = (tx, cur, now) => save(tx, cur, { rejectionCount: 0, cooldownUntil: null }, now);

module.exports = { ref, read, lock, release, reset };
