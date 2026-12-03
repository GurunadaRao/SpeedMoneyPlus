const { auth } = require('../config/firebase');
const config = require('../config');
const { AppError } = require('../errors');
const adminRepo = require('../admin/admin.repository');
const agentRepo = require('../agent/agent.repository');

const bearer = (req) => {
  const m = /^Bearer (.+)$/.exec(req.headers.authorization || '');
  if (!m) throw new AppError(401, 'UNAUTHENTICATED');
  return m[1];
};

// Customers get the same live check as admins/agents:
//  - checkRevoked=true: a revoked / disabled / deleted account is rejected on the very next call instead of
//    staying valid until the 1-hour ID token expires (outside the emulator the SDK makes NO backend call without it).
//  - the `customer` role claim is REQUIRED. A token with no role (a legacy or other-app Firebase user) is not a customer.
const verifyCustomerAuth = async (req, _res, next) => {
  try {
    const decoded = await auth().verifyIdToken(bearer(req), true);
    if (decoded.role !== 'customer') throw new AppError(403, 'FORBIDDEN');
    req.user = { uid: decoded.uid, role: 'customer' };
    next();
  } catch (e) {
    next(e instanceof AppError ? e : new AppError(401, 'UNAUTHENTICATED'));
  }
};

// Admin requests are checked against live state, not just the token:
//  1. checkRevoked=true: logout / suspension (revokeRefreshTokens) takes effect on the very next call.
//  2. the admins/{uid} doc must exist and be `active`.
//  3. absolute session limit from sign-in time (auth_time), however often the token is refreshed.
// ponytail: one Firestore read per admin request; add a short cache only if admin traffic ever warrants it.
const verifyAdminAuth = async (req, _res, next) => {
  try {
    const decoded = await auth().verifyIdToken(bearer(req), true);
    if (decoded.role !== 'admin') throw new AppError(403, 'FORBIDDEN');
    if (Date.now() / 1000 - decoded.auth_time > config.policy.adminSessionHours * 3600) throw new AppError(401, 'SESSION_EXPIRED');
    const admin = await adminRepo.getAdmin(decoded.uid);
    if (!admin || admin.status !== 'active') throw new AppError(401, 'UNAUTHENTICATED');
    req.admin = admin;
    req.user = { uid: admin.adminId, role: 'admin', adminRole: admin.role };
    next();
  } catch (e) {
    next(e instanceof AppError ? e : new AppError(401, 'UNAUTHENTICATED'));
  }
};

// Field agents: same live checks as admins (revocation, absolute session limit, agents/{uid} must be active).
const verifyAgentAuth = async (req, _res, next) => {
  try {
    const decoded = await auth().verifyIdToken(bearer(req), true);
    if (decoded.role !== 'agent') throw new AppError(403, 'FORBIDDEN');
    if (Date.now() / 1000 - decoded.auth_time > config.policy.agentSessionHours * 3600) throw new AppError(401, 'SESSION_EXPIRED');
    const agent = await agentRepo.getAgent(decoded.uid);
    if (!agent || agent.status !== 'active') throw new AppError(401, 'UNAUTHENTICATED');
    req.user = { uid: decoded.uid, role: 'agent' };
    next();
  } catch (e) {
    next(e instanceof AppError ? e : new AppError(401, 'UNAUTHENTICATED'));
  }
};

module.exports = { verifyCustomerAuth, verifyAdminAuth, verifyAgentAuth };
