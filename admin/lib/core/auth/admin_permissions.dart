/// What each admin role may do. This mirrors `server/src/security/permissions.js` and exists ONLY to hide controls
/// the signed-in admin could not use anyway. The server enforces every permission; a stale copy here can never grant access.
abstract final class AdminPermission {
  static const productsRead = 'products.read';
  static const productsWrite = 'products.write';
  static const chargesWrite = 'charges.write';
  static const loansRead = 'loans.read';
  static const loansReview = 'loans.review';
  static const loansDecide = 'loans.decide';
  static const bankVerify = 'bank.verify';
  static const loansDisburse = 'loans.disburse';
  static const paymentsRecord = 'payments.record';
  static const paymentsReverse = 'payments.reverse';
  static const piiRead = 'pii.read';
  static const profileEditsReview = 'profile_edits.review';
  static const lendingReset = 'lending.reset';
  static const usersManage = 'users.manage';
  static const agentsManage = 'agents.manage';
  static const staffManage = 'staff.manage';
  static const reportsRead = 'reports.read';
  static const auditRead = 'audit.read';
  static const configManage = 'config.manage';
  static const adjustmentsRequest = 'adjustments.request';
  static const adjustmentsApprove = 'adjustments.approve';
  static const grievancesManage = 'grievances.manage';
  static const riskRead = 'risk.read';
  static const riskManage = 'risk.manage';
  static const accountingRead = 'accounting.read';
  static const accountingManage = 'accounting.manage';
  static const contentManage = 'content.manage';
  static const notaryManage = 'notary.manage';
}

const _admin = {
  AdminPermission.productsRead, AdminPermission.productsWrite, AdminPermission.chargesWrite,
  AdminPermission.loansRead, AdminPermission.loansReview, AdminPermission.loansDecide, AdminPermission.bankVerify,
  AdminPermission.loansDisburse, AdminPermission.paymentsRecord, AdminPermission.paymentsReverse,
  AdminPermission.piiRead, AdminPermission.profileEditsReview, AdminPermission.lendingReset, AdminPermission.usersManage,
  AdminPermission.agentsManage, AdminPermission.reportsRead, AdminPermission.auditRead,
  AdminPermission.adjustmentsRequest, AdminPermission.adjustmentsApprove, AdminPermission.grievancesManage,
  AdminPermission.riskRead, AdminPermission.riskManage, AdminPermission.accountingRead, AdminPermission.accountingManage,
  AdminPermission.contentManage, AdminPermission.notaryManage,
};

const Map<String, Set<String>> _rolePermissions = {
  // staff.manage and config.manage are super_admin only.
  'super_admin': {..._admin, AdminPermission.staffManage, AdminPermission.configManage},
  'admin': _admin,
  'underwriter': {
    AdminPermission.productsRead, AdminPermission.loansRead, AdminPermission.loansReview, AdminPermission.loansDecide,
    AdminPermission.bankVerify, AdminPermission.piiRead, AdminPermission.profileEditsReview, AdminPermission.reportsRead,
    AdminPermission.riskRead,
  },
  'support': {AdminPermission.productsRead, AdminPermission.loansRead, AdminPermission.reportsRead, AdminPermission.grievancesManage},
};

/// Whether [role] holds [permission]. Unknown roles hold nothing.
bool roleCan(String? role, String permission) => _rolePermissions[role]?.contains(permission) ?? false;
