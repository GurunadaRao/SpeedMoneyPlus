// Admin-authored loan products. Money in paise, rates in basis points (flat, TOTAL for the tenure — see finance/pricing).
//   loan_products/{lp_…} = { productId, title, description, status: draft|live|inactive, minAmountPaise, maxAmountPaise,
//     amountStepPaise, amountChipsPaise, tiers:[{tenureMonths, flatRateBps}], frequencies, chargeCodes, assetDocThresholdPaise,
//     version, createdBy, updatedBy, createdAt, updatedAt }
// Products are never deleted; "inactive" hides them. In-flight loans keep their own snapshot (see application.service).
const { z } = require('zod');
const { db } = require('../config/firebase');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const idempotency = require('../lib/idempotency');
const { quote } = require('../finance');
const charges = require('./charges.service');
const { newId } = require('./common');
const { dto } = require('../security/dto');

const col = () => db().collection('loan_products');

const tierSchema = z.object({ tenureMonths: z.number().int().min(1).max(60), flatRateBps: z.number().int().min(1).max(10000) }).strict();
const bodySchema = z.object({
  title: z.string().trim().min(2).max(80),
  description: z.string().trim().max(500).default(''),
  status: z.enum(['draft', 'live', 'inactive']),
  minAmountPaise: z.number().int().min(100),
  maxAmountPaise: z.number().int().min(100),
  amountStepPaise: z.number().int().min(100),
  amountChipsPaise: z.array(z.number().int()).max(8).default([]), // quick-pick amounts; the slider still allows any step
  tiers: z.array(tierSchema).min(1).max(12),
  frequencies: z.array(z.enum(['monthly', 'biweekly'])).min(1).max(2),
  chargeCodes: z.array(z.string().regex(charges.CODE)).max(10).default(['platform_charge', 'service_charge']),
  assetDocThresholdPaise: z.number().int().min(100).nullable().default(null),
  expectedVersion: z.number().int().min(1).optional(),
}).strict().superRefine((v, ctx) => {
  const bad = (path, message) => ctx.addIssue({ code: 'custom', path: [path], message });
  if (v.minAmountPaise > v.maxAmountPaise) bad('maxAmountPaise', 'max must be >= min');
  if (v.minAmountPaise % v.amountStepPaise || (v.maxAmountPaise - v.minAmountPaise) % v.amountStepPaise) bad('amountStepPaise', 'min and max must be multiples of the step');
  if (v.amountChipsPaise.some((a) => a < v.minAmountPaise || a > v.maxAmountPaise || (a - v.minAmountPaise) % v.amountStepPaise)) bad('amountChipsPaise', 'each chip must be a step between min and max');
  if (new Set(v.amountChipsPaise).size !== v.amountChipsPaise.length) bad('amountChipsPaise', 'duplicate chip');
  if (new Set(v.tiers.map((t) => t.tenureMonths)).size !== v.tiers.length) bad('tiers', 'duplicate tenure');
  if (new Set(v.frequencies).size !== v.frequencies.length) bad('frequencies', 'duplicate frequency');
  if (new Set(v.chargeCodes).size !== v.chargeCodes.length) bad('chargeCodes', 'duplicate charge code');
  if (v.assetDocThresholdPaise !== null && v.assetDocThresholdPaise > v.maxAmountPaise) bad('assetDocThresholdPaise', 'above max amount');
});

const customerDto = dto({
  productId: true, title: true, description: true, minAmountPaise: true, maxAmountPaise: true, amountStepPaise: true, amountChipsPaise: [true],
  tiers: [{ tenureMonths: true, flatRateBps: true }], frequencies: [true],
});
const adminDto = dto({
  productId: true, title: true, description: true, status: true, minAmountPaise: true, maxAmountPaise: true, amountStepPaise: true, amountChipsPaise: [true],
  tiers: [{ tenureMonths: true, flatRateBps: true }], frequencies: [true], chargeCodes: [true], assetDocThresholdPaise: true,
  version: true, createdBy: true, updatedBy: true, createdAt: true, updatedAt: true,
});

// A live product must price correctly at its extremes, and its payout must stay above the floor.
async function assertSellable(p, reader) {
  const snaps = await Promise.all(p.chargeCodes.map((c) => reader.get(db().collection('loan_charges').doc(c))));
  const missing = p.chargeCodes.filter((_, i) => !snaps[i].exists);
  if (missing.length) throw new AppError(422, 'UNKNOWN_CHARGE_CODE', undefined, { codes: missing });
  const active = snaps.map((s) => s.data()).filter((c) => c.active);
  charges.assertNetFloor(p.minAmountPaise, active, p.title);
  for (const t of p.tiers) {
    for (const principalPaise of [p.minAmountPaise, p.maxAmountPaise]) {
      for (const frequency of p.frequencies) quote({ principalPaise, flatRateBps: t.flatRateBps, tenureMonths: t.tenureMonths, frequency, charges: active });
    }
  }
}

const sortTiers = (tiers) => [...tiers].sort((a, b) => a.tenureMonths - b.tenureMonths);
const normalize = (body) => ({ ...body, tiers: sortTiers(body.tiers), amountChipsPaise: [...body.amountChipsPaise].sort((a, b) => a - b) });

async function create(rawBody, adminId, idemKey) {
  const body = bodySchema.parse(rawBody);
  if (body.expectedVersion !== undefined) throw new AppError(400, 'VALIDATION_ERROR');
  await charges.ensureDefaults();
  return db().runTransaction(async (tx) => {
    const idem = await idempotency.begin(tx, adminId, idemKey, rawBody);
    if (idem.replay !== undefined) return idem.replay;
    if (body.status === 'live') await assertSellable(body, tx);
    const now = new Date();
    const productId = newId('lp');
    const doc = { ...normalize(body), productId, version: 1, createdBy: adminId, updatedBy: adminId, createdAt: now, updatedAt: now };
    delete doc.expectedVersion;
    tx.create(col().doc(productId), doc);
    audit(tx, { type: 'loan_product_created', uid: adminId, meta: { productId, status: doc.status } });
    const response = adminDto(doc);
    idempotency.finish(tx, idem, adminId, response, now);
    return response;
  });
}

async function replace(productId, rawBody, adminId) {
  const body = bodySchema.parse(rawBody);
  if (body.expectedVersion === undefined) throw new AppError(400, 'VALIDATION_ERROR');
  return db().runTransaction(async (tx) => {
    const snap = await tx.get(col().doc(productId));
    if (!snap.exists) throw new AppError(404, 'NOT_FOUND');
    const cur = snap.data();
    if (cur.version !== body.expectedVersion) throw new AppError(409, 'VERSION_CONFLICT');
    if (body.status === 'live') await assertSellable(body, tx);
    const now = new Date();
    const doc = { ...normalize(body), productId, version: cur.version + 1, createdBy: cur.createdBy, updatedBy: adminId, createdAt: cur.createdAt, updatedAt: now };
    delete doc.expectedVersion;
    tx.set(col().doc(productId), doc);
    audit(tx, { type: 'loan_product_updated', uid: adminId, meta: { productId, status: doc.status, version: doc.version } });
    return adminDto(doc);
  });
}

async function adminList() {
  return { products: (await col().orderBy('createdAt', 'desc').limit(200).get()).docs.map((d) => adminDto(d.data())) };
}

async function adminGet(productId) {
  const s = await col().doc(productId).get();
  if (!s.exists) throw new AppError(404, 'NOT_FOUND');
  return adminDto(s.data());
}

async function customerList() {
  return { products: (await col().where('status', '==', 'live').get()).docs.map((d) => customerDto(d.data())).sort((a, b) => a.minAmountPaise - b.minAmountPaise) };
}

// Raw product for pricing (server-internal; never returned to a client as is).
async function getLive(productId, reader = null) {
  const s = await (reader ? reader.get(col().doc(productId)) : col().doc(productId).get());
  if (!s.exists || s.data().status !== 'live') throw new AppError(404, 'PRODUCT_NOT_AVAILABLE');
  return s.data();
}

module.exports = { create, replace, adminList, adminGet, customerList, getLive };
