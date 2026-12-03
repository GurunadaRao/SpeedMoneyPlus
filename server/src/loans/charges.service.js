// Admin-configurable charges (platform charge, service charge, …). Stored in Firestore, never hardcoded:
//   loan_charges/{code} = { code, label, type: 'fixed'|'percent', value, active, version, createdAt, updatedAt, updatedBy }
// `value` is paise for 'fixed' and basis points of the principal for 'percent'. Charges are deducted from the payout.
// A charge change never touches existing loans: each loan snapshots the charges it was quoted with.
const { z } = require('zod');
const { db } = require('../config/firebase');
const config = require('../config');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { chargeAmount } = require('../finance');

const col = () => db().collection('loan_charges');
const CODE = /^[a-z][a-z0-9_]{2,39}$/;
const MAX_PERCENT_BPS = 3000; // 30%
const MAX_FIXED_PAISE = 5_000_000; // ₹50,000

const DEFAULTS = [
  { code: 'platform_charge', label: 'Platform charge', type: 'fixed', value: 50000, active: true }, // ₹500
  { code: 'service_charge', label: 'Service charge', type: 'fixed', value: 5000, active: true }, // ₹50
];

const bodySchema = z.object({
  label: z.string().trim().min(2).max(60),
  type: z.enum(['fixed', 'percent']),
  value: z.number().int().min(0),
  active: z.boolean(),
  expectedVersion: z.number().int().min(1).optional(),
}).strict().superRefine((v, ctx) => {
  if (v.type === 'percent' && v.value > MAX_PERCENT_BPS) ctx.addIssue({ code: 'custom', path: ['value'], message: 'percent charge too high' });
  if (v.type === 'fixed' && v.value > MAX_FIXED_PAISE) ctx.addIssue({ code: 'custom', path: ['value'], message: 'fixed charge too high' });
});

const toDoc = (d) => ({ code: d.code, label: d.label, type: d.type, value: d.value, active: d.active, version: d.version });

// Total charges on `principalPaise` for the given charge docs (inactive ones are skipped).
const totalFor = (principalPaise, charges) =>
  charges.filter((c) => c.active).reduce((s, c) => s + chargeAmount(c, principalPaise), 0);

// Net payout must stay positive and above the policy floor at a product's minimum amount (the worst case).
function assertNetFloor(minAmountPaise, charges, what) {
  if (minAmountPaise - totalFor(minAmountPaise, charges) < config.policy.minNetDisbursalPaise) {
    throw new AppError(422, 'CHARGES_TOO_HIGH', undefined, { what });
  }
}

async function ensureDefaults() {
  const snap = await col().limit(1).get();
  if (!snap.empty) return;
  const now = new Date();
  await Promise.all(DEFAULTS.map((c) => col().doc(c.code).create({ ...c, version: 1, createdAt: now, updatedAt: now, updatedBy: 'system' }).catch((e) => {
    if (e.code !== 6) throw e; // 6 = ALREADY_EXISTS: another instance seeded first
  })));
}

async function list() {
  await ensureDefaults();
  return { charges: (await col().orderBy('code').get()).docs.map((d) => toDoc(d.data())) };
}

// Read the active charge docs a product refers to (missing ones are simply not applied). `reader` is a transaction or null.
async function readForProduct(product, reader = null) {
  const snaps = await Promise.all(product.chargeCodes.map((c) => (reader ? reader.get(col().doc(c)) : col().doc(c).get())));
  return snaps.filter((s) => s.exists).map((s) => s.data()).filter((c) => c.active);
}

async function upsert(code, rawBody, adminId) {
  if (!CODE.test(code)) throw new AppError(400, 'INVALID_CHARGE_CODE');
  const body = bodySchema.parse(rawBody);
  await ensureDefaults();
  return db().runTransaction(async (tx) => {
    const ref = col().doc(code);
    const [snap, products] = await Promise.all([tx.get(ref), tx.get(db().collection('loan_products').where('status', 'in', ['draft', 'live']).limit(200))]);
    const now = new Date();
    if (snap.exists && body.expectedVersion !== snap.data().version) throw new AppError(409, 'VERSION_CONFLICT');
    if (!snap.exists && body.expectedVersion !== undefined) throw new AppError(409, 'VERSION_CONFLICT');
    const next = { code, label: body.label, type: body.type, value: body.value, active: body.active };

    // Re-check every product that uses this charge against the net-payout floor, with the new value in place.
    for (const p of products.docs.map((d) => d.data()).filter((x) => x.chargeCodes.includes(code))) {
      const others = (await Promise.all(p.chargeCodes.filter((c) => c !== code).map((c) => tx.get(col().doc(c))))).filter((s) => s.exists).map((s) => s.data());
      assertNetFloor(p.minAmountPaise, [...others, next], p.productId);
    }

    const doc = { ...next, version: snap.exists ? snap.data().version + 1 : 1, updatedAt: now, updatedBy: adminId, createdAt: snap.exists ? snap.data().createdAt : now };
    tx.set(ref, doc);
    audit(tx, { type: 'loan_charge_updated', uid: adminId, meta: { code, type: next.type, value: next.value, active: next.active, version: doc.version } });
    return toDoc(doc);
  });
}

module.exports = { list, upsert, readForProduct, ensureDefaults, assertNetFloor, totalFor, DEFAULTS, CODE };
