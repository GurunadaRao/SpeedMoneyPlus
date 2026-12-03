const { db } = require('../config/firebase');
const { redact } = require('../security/redact');

// Append-only; call inside a transaction, after all reads. Keep `meta` PII-light (it is redacted as a backstop).
function audit(tx, { type, uid, meta = {} }) {
  tx.create(db().collection('audit_events').doc(), { type, uid, meta: redact(meta), at: new Date() });
}

module.exports = { audit };
