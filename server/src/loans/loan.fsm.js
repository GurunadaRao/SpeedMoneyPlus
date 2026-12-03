// Loan lifecycle states. One status plus a checklist on the loan; every transition goes through this table.
//   UNDER_REVIEW → APPROVED → ACTIVE (money disbursed) → CLOSED;   REJECTED / CANCELLED end a loan early.
// "Overdue" is not a status: it is derived from the schedule.
const { defineFsm } = require('../lib/fsm');
const config = require('../config');
const { inDays } = require('../lib/ttl');

const fsm = defineFsm({
  UNDER_REVIEW: { approve: 'APPROVED', reject: 'REJECTED', cancel: 'CANCELLED' },
  APPROVED: { disburse: 'ACTIVE', reject: 'REJECTED', cancel: 'CANCELLED' },
  ACTIVE: { close: 'CLOSED' },
  CLOSED: { reopen: 'ACTIVE' }, // only when a payment on a closed loan is reversed
  REJECTED: {},
  CANCELLED: {},
});

const OPEN_STATES = ['UNDER_REVIEW', 'APPROVED', 'ACTIVE']; // hold the customer's single-loan lock
const TERMINAL_STATES = ['CLOSED', 'REJECTED', 'CANCELLED'];

// Set on every move into a terminal state: when the sensitive KYC/bank data and uploaded files must be deleted.
const terminalFields = (now) => ({ piiPurgeAt: config.policy.piiRetentionDays == null ? null : inDays(config.policy.piiRetentionDays, now), piiPurged: false });

module.exports = { fsm, OPEN_STATES, TERMINAL_STATES, terminalFields };
