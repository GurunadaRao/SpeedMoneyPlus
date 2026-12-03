// Role → permission table (deny by default). A route declares the permission it needs; nothing else grants access.
const { AppError } = require('../errors');

const ALL = [
  'products.read', 'products.write', 'charges.write',
  'loans.read', 'loans.review', 'loans.decide', 'bank.verify', 'loans.disburse',
  'payments.record', 'payments.reverse', 'pii.read', 'profile_edits.review', 'lending.reset',
  'agent.collect', 'users.manage', 'loans.delete', 'agents.manage', 'staff.manage',
  'reports.read', 'audit.read', 'config.manage', 'adjustments.request', 'adjustments.approve', 'grievances.manage', 'risk.read', 'risk.manage', 'accounting.read', 'accounting.manage',
  'messaging.read', 'messaging.manage', 'content.manage', 'reports.manage',
  'notary.manage', // notary documents kept under a customer: admins only (not underwriters, support or agents)
];

const ADMIN_ROLES = {
  super_admin: ALL.filter((p) => p !== 'agent.collect'),
  admin: ['products.read', 'products.write', 'charges.write', 'loans.read', 'loans.review', 'loans.decide', 'bank.verify',
    'loans.disburse', 'payments.record', 'payments.reverse', 'pii.read', 'profile_edits.review', 'lending.reset', 'users.manage', 'loans.delete',
    'agents.manage', 'reports.read', 'audit.read', 'adjustments.request', 'adjustments.approve', 'grievances.manage', 'risk.read', 'risk.manage', 'accounting.read', 'accounting.manage', 'messaging.read', 'messaging.manage', 'content.manage', 'reports.manage', 'notary.manage'], // staff.manage (admin accounts) and config.manage are super_admin only
  underwriter: ['products.read', 'loans.read', 'loans.review', 'loans.decide', 'bank.verify', 'pii.read', 'profile_edits.review', 'reports.read', 'risk.read'],
  support: ['products.read', 'loans.read', 'reports.read', 'grievances.manage', 'messaging.read'], // read-only, masked data only
};
const AGENT = ['agent.collect'];

// req.user comes from verifyAdminAuth ({ role:'admin', adminRole }) or verifyAgentAuth ({ role:'agent' }).
function permissionsOf(user) {
  if (user?.role === 'admin') return Object.hasOwn(ADMIN_ROLES, user.adminRole) ? ADMIN_ROLES[user.adminRole] : [];
  if (user?.role === 'agent') return AGENT;
  return []; // customers and anything unknown hold no staff permissions
}

const can = (user, permission) => permissionsOf(user).includes(permission);

function requirePermission(...needed) {
  const unknown = needed.filter((p) => !ALL.includes(p));
  if (!needed.length || unknown.length) throw new Error(`requirePermission: unknown permission(s) ${unknown.join(', ') || '(none given)'}`);
  return (req, _res, next) => (needed.every((p) => can(req.user, p)) ? next() : next(new AppError(403, 'FORBIDDEN')));
}

module.exports = { ALL, ADMIN_ROLES, permissionsOf, can, requirePermission };
