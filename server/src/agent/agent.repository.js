// Field-collection agents. Server-only collections (created by an admin through the API or the emulator test helper):
//   agents/{agentId}            { agentId, name, email, emailLower, phone, status: 'active'|'suspended', cashInHandPaise, … }
//   agent_credentials/{agentId} password hash + lockout counters (never returned by any API)
//   agent_email_index/{email}   uniqueness key → agentId
const { createStaffAccounts } = require('../lib/staffAccounts');

const accounts = createStaffAccounts({
  kind: 'agent', profiles: 'agents', credentials: 'agent_credentials', emailIndex: 'agent_email_index', idField: 'agentId', idPrefix: 'agt',
});

async function findByEmail(emailLower) {
  const found = await accounts.findByEmail(emailLower);
  return found && { agent: found.account, credentials: found.credentials };
}

const create = ({ email, name, phone, passwordRecord, createdBy }) =>
  accounts.create({ email, name, phone, cashInHandPaise: 0, passwordRecord, createdBy });

module.exports = {
  findByEmail, create, getAgent: accounts.get, setPassword: accounts.setPassword, agentRef: accounts.profileRef,
  recordFailure: accounts.recordFailure, recordSuccess: accounts.recordSuccess, recordLogout: accounts.recordLogout,
};
