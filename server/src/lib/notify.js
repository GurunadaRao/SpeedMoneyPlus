const { db } = require('../config/firebase');
const config = require('../config');
const { inDays } = require('./ttl');

const stamp = () => {
  const now = new Date();
  return { read: false, createdAt: now, expireAt: inDays(config.policy.notificationRetentionDays, now) }; // expireAt = TTL field
};

// Call inside a transaction, after all reads. Texts are PII-free (details live in-app via requestId).
function notifyCustomer(tx, uid, { type, requestId, title, body }) {
  tx.create(db().collection(`users/${uid}/notifications`).doc(), { type, requestId, title, body, ...stamp() });
}

// Shared admin queue. (Report: per-admin `admins/{uid}/inbox` via a trigger; we have no admin roster
// here, so one collection that every admin reads through the API.)
function notifyAdmins(tx, { type, requestId, title, body }) {
  tx.create(db().collection('admin_inbox').doc(), { type, requestId, title, body, ...stamp() });
}

// Field agents read theirs through GET /api/agent/notifications.
function notifyAgent(tx, agentId, { type, requestId, title, body }) {
  tx.create(db().collection(`agents/${agentId}/notifications`).doc(), { type, requestId, title, body, ...stamp() });
}

module.exports = { notifyCustomer, notifyAdmins, notifyAgent };
