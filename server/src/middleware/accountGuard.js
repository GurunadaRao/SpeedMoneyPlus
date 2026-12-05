// Refuses customer writes while an account is suspended (or archived / legacy erased). Reads are always allowed, and so is paying an
// instalment: a suspended customer must still be able to repay (Phase 3 M1.3).
// Mount after verifyCustomerAuth. `allow` lists request paths (relative to the router) that stay open.
const { db } = require('../config/firebase');
const { AppError } = require('../errors');

const BLOCKED = { suspended: 'ACCOUNT_SUSPENDED', archived: 'ACCOUNT_ARCHIVED', erased: 'ACCOUNT_ERASED' };

function writableAccount({ allow = [] } = {}) {
  return async (req, _res, next) => {
    try {
      if (req.method === 'GET' || allow.some((re) => re.test(req.path))) return next();
      const status = (await db().doc(`users/${req.user.uid}`).get()).data()?.accountStatus;
      if (BLOCKED[status]) throw new AppError(403, BLOCKED[status]);
      next();
    } catch (e) {
      next(e);
    }
  };
}

module.exports = { writableAccount };
