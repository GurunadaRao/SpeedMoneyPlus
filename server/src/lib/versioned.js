// Optimistic-concurrency update inside a transaction. `current` is the doc data read earlier in the same
// transaction. `version` and `updatedAt` always come last so a patch can never overwrite them.
const { AppError } = require('../errors');

function bump(tx, ref, current, patch, { expectedVersion, now = new Date() } = {}) {
  if (expectedVersion !== undefined && expectedVersion !== current.version) throw new AppError(409, 'VERSION_CONFLICT');
  const version = current.version + 1;
  tx.update(ref, { ...patch, version, updatedAt: now });
  return version;
}

module.exports = { bump };
