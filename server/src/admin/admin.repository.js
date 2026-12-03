// Firestore access for admin accounts. Only this file knows the collection layout.
//   admins/{adminId}            profile, no secrets
//   admin_credentials/{adminId} password hash + lockout counters (server-only, never returned by any API)
//   admin_email_index/{email}   uniqueness key → adminId
const { createStaffAccounts } = require('../lib/staffAccounts');

const ROLES = ['super_admin', 'admin', 'underwriter', 'support'];
const accounts = createStaffAccounts({
  kind: 'admin', profiles: 'admins', credentials: 'admin_credentials', emailIndex: 'admin_email_index', idField: 'adminId', idPrefix: 'adm',
});

async function findByEmail(emailLower) {
  const found = await accounts.findByEmail(emailLower);
  return found && { admin: found.account, credentials: found.credentials };
}

async function create({ email, name, role, passwordRecord, createdBy = 'cli' }) {
  if (!ROLES.includes(role)) throw new Error(`role must be one of ${ROLES.join(', ')}`);
  return accounts.create({ email, name, role, passwordRecord, createdBy });
}

module.exports = {
  ROLES, findByEmail, create, getAdmin: accounts.get, setPassword: accounts.setPassword, adminRef: accounts.profileRef,
  recordFailure: accounts.recordFailure, recordSuccess: accounts.recordSuccess, recordLogout: accounts.recordLogout,
};
