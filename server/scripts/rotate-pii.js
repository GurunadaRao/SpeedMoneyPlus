// Re-encrypt stored identifiers under the ACTIVE master key (run after adding a new key version and making it active).
//   PII rotation: 1) add "2" to PII_KEYS, set PII_ACTIVE_KEY=2, deploy   2) npm run pii:rotate -- --dry-run   3) npm run pii:rotate
//   4) when the report says 0 records are still on older versions, the old key may be removed from PII_KEYS.
// Safe to re-run: records already on the active version are skipped. Nothing is printed except counts (never values).
const { parseArgs } = require('node:util');
const { db } = require('../src/config/firebase');
const { getPii } = require('../src/security/pii');

const FIELDS = ['aadhaar', 'pan', 'bankAccount'];

async function main() {
  const { values } = parseArgs({ options: { 'dry-run': { type: 'boolean', default: false } } });
  const pii = getPii();
  let seen = 0; let rotated = 0; let current = 0;
  const snap = await db().collection('loan_pii').get();
  for (const d of snap.docs) {
    const data = d.data();
    const update = {};
    for (const f of FIELDS) {
      if (!data[f]) continue;
      seen += 1;
      if (pii.keyVersionOf(data[f]) === pii.activeVersion) { current += 1; continue; }
      update[f] = pii.rotate(data[f], `loan_pii/${d.id}#${f}`);
      rotated += 1;
    }
    if (Object.keys(update).length && !values['dry-run']) await d.ref.update({ ...update, updatedAt: new Date() });
  }
  console.log(`${values['dry-run'] ? '[dry run] ' : ''}fields: ${seen}, already on key v${pii.activeVersion}: ${current}, ${values['dry-run'] ? 'would rotate' : 'rotated'}: ${rotated}`);
}

main().catch((e) => { console.error('rotation failed:', e.code || e.message); process.exit(1); });
