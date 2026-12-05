// Quote → apply → read → cancel. The loan is created by ONE transaction that also takes the customer's single-loan lock,
// freezes the quote (so later product/charge edits never change this loan) and links the verified referral.
//   loans/{SML…} = { loanId, uid, status, product{productId,title,version}, terms{principalPaise,tenureMonths,flatRateBps,frequency},
//     quote{frozen: interest, total, instalments[], charges[], net payout, APR}, employment{}, nominee{}, referral{}|null,
//     assetDocRequired, checklist{}, returns{}, kyc|null, bank|null, version, createdAt, updatedAt, … }
const { z } = require('zod');
const { db } = require('../config/firebase');
const config = require('../config');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const idempotency = require('../lib/idempotency');
const { notifyAdmins, notifyCustomer } = require('../lib/notify');
const { bump } = require('../lib/versioned');
const { phone, personName } = require('../lib/validators');
const { quote: price } = require('../finance');
const products = require('./products.service');
const charges = require('./charges.service');
const referrals = require('./referral.service');
const lending = require('./lending');
const { fsm, terminalFields } = require('./loan.fsm');
const { newLoanId, ID, loanRef, timeline } = require('./common');
const { customerLoan } = require('./dto');
const { nomineeStorage } = require('./schemas');

const productId = z.string().regex(ID('lp'));
const quoteSchema = z.object({
  productId,
  principalPaise: z.number().int().positive(),
  tenureMonths: z.number().int().positive(),
  frequency: z.enum(['monthly', 'biweekly']),
}).strict();

const applySchema = quoteSchema.extend({
  employmentType: z.enum(['salaried', 'self_employed', 'micro_enterprise', 'agriculture']),
  monthlyIncomePaise: z.number().int().positive(),
  employerName: z.string().trim().min(2).max(100),
  employerAddress: z.string().trim().min(5).max(200),
  nominee: z.object({ name: personName, phone, relationship: z.enum(['spouse', 'parent', 'sibling', 'friend', 'other']) }).strict(),
  referralId: z.string().regex(ID('ref')).optional(),
}).strict();

// Price a request against a product and the currently active charges. All rule violations are 422 with a stable code.
function priceFor(product, activeCharges, { principalPaise, tenureMonths, frequency }) {
  if (principalPaise < product.minAmountPaise || principalPaise > product.maxAmountPaise) throw new AppError(422, 'AMOUNT_OUT_OF_RANGE');
  if ((principalPaise - product.minAmountPaise) % product.amountStepPaise) throw new AppError(422, 'AMOUNT_NOT_ON_STEP');
  const tier = product.tiers.find((t) => t.tenureMonths === tenureMonths);
  if (!tier) throw new AppError(422, 'TENURE_NOT_OFFERED');
  if (!product.frequencies.includes(frequency)) throw new AppError(422, 'FREQUENCY_NOT_OFFERED');
  let q;
  try {
    q = price({ principalPaise, flatRateBps: tier.flatRateBps, tenureMonths, frequency, charges: activeCharges });
  } catch {
    throw new AppError(422, 'CHARGES_TOO_HIGH');
  }
  if (q.netDisbursalPaise < config.policy.minNetDisbursalPaise) throw new AppError(422, 'CHARGES_TOO_HIGH');
  const label = Object.fromEntries(activeCharges.map((c) => [c.code, c.label]));
  return { tier, quote: { ...q, charges: q.charges.map((c) => ({ code: c.code, label: label[c.code], amountPaise: c.amountPaise })) } };
}

async function quote(rawBody) {
  const b = quoteSchema.parse(rawBody);
  const product = await products.getLive(b.productId);
  const { tier, quote: q } = priceFor(product, await charges.readForProduct(product), b);
  return { terms: { principalPaise: b.principalPaise, tenureMonths: b.tenureMonths, frequency: b.frequency, flatRateBps: tier.flatRateBps }, quote: q };
}

// Whole years from a YYYY-MM-DD birth date to today's date in India; null when there is no usable date.
const { ageOn } = require('../lib/age');

async function apply(uid, rawBody, idemKey) {
  const b = applySchema.parse(rawBody);
  if (config.policy.referralRequired && !b.referralId) throw new AppError(422, 'REFERRAL_REQUIRED');
  return db().runTransaction(async (tx) => {
    const idem = await idempotency.begin(tx, uid, idemKey, rawBody);
    if (idem.replay !== undefined) return idem.replay;
    const now = new Date();

    // ── reads (all before any write) ──
    const [userSnap, lp, product] = await Promise.all([tx.get(db().doc(`users/${uid}`)), lending.read(tx, uid), products.getLive(b.productId, tx)]);
    const user = userSnap.exists ? userSnap.data() : null;
    if (!user || !user.onboardingCompletedAt) throw new AppError(403, 'ONBOARDING_INCOMPLETE');
    if (!['pending_kyc', 'active'].includes(user.accountStatus)) throw new AppError(403, 'ACCOUNT_NOT_ELIGIBLE');
    const age = ageOn(user.dob, now);
    if (age === null || age < config.policy.minApplicantAge || age > config.policy.maxApplicantAge) throw new AppError(403, 'AGE_NOT_ELIGIBLE');
    if (lp.activeLoanId) throw new AppError(409, 'ACTIVE_LOAN_EXISTS');
    if ((lp.rejectionCount || 0) >= config.policy.maxRejections) throw new AppError(403, 'REAPPLY_LIMIT');
    if (lp.cooldownUntil && lp.cooldownUntil.toMillis() > now.getTime()) {
      throw new AppError(403, 'REAPPLY_COOLDOWN', undefined, { cooldownUntil: lp.cooldownUntil.toDate().toISOString() });
    }
    if (b.monthlyIncomePaise < config.policy.minMonthlyIncomePaise) throw new AppError(422, 'INCOME_TOO_LOW');
    if (b.nominee.phone === user.phone) throw new AppError(422, 'INVALID_NOMINEE_PHONE');
    const activeCharges = await charges.readForProduct(product, tx);
    const { tier, quote: frozen } = priceFor(product, activeCharges, b);
    const ref = b.referralId ? await referrals.readForAttach(tx, uid, b.referralId, { applicantPhone: user.phone, nomineePhone: b.nominee.phone }) : null;

    // ── writes ──
    const loanId = newLoanId();
    const loan = {
      loanId, uid, status: 'UNDER_REVIEW',
      product: { productId: product.productId, title: product.title, version: product.version },
      terms: { principalPaise: b.principalPaise, tenureMonths: b.tenureMonths, flatRateBps: tier.flatRateBps, frequency: b.frequency },
      quote: frozen,
      employment: { type: b.employmentType, monthlyIncomePaise: b.monthlyIncomePaise, employerName: b.employerName, employerAddress: b.employerAddress },
      nominee: nomineeStorage(loanId, b.nominee),
      referral: ref ? { referralId: ref.referralId, name: ref.name ?? null, phoneMasked: ref.phoneMasked, verifiedAt: ref.verifiedAt } : null,
      assetDocRequired: product.assetDocThresholdPaise !== null && b.principalPaise >= product.assetDocThresholdPaise,
      checklist: { documentsSubmitted: false, kycVerified: false, bankSubmitted: false, bankVerified: false, agreementSigned: false },
      returns: {}, kyc: null, bank: null, slaNotified: false, version: 1, createdAt: now, updatedAt: now,
    };
    tx.create(loanRef(loanId), loan);
    lending.lock(tx, lp, loanId, now);
    if (ref) referrals.attach(tx, ref.referralId, loanId, now);
    timeline(tx, loanId, 'submitted', 'Application submitted', now);
    audit(tx, { type: 'loan_submitted', uid, meta: { loanId, productId: product.productId, principalPaise: b.principalPaise, tenureMonths: b.tenureMonths, referral: !!ref } });
    notifyAdmins(tx, { type: 'loan_submitted', requestId: loanId, title: 'New loan application', body: 'A loan application is waiting for review.' });
    notifyCustomer(tx, uid, { type: 'loan_submitted', requestId: loanId, title: 'Application received', body: 'We received your loan application and will review it shortly.' });
    const response = customerLoan(loan);
    idempotency.finish(tx, idem, uid, response, now);
    return response;
  });
}

// A missing loan and somebody else's loan are indistinguishable (404).
async function ownedLoan(uid, loanId) {
  const s = await loanRef(loanId).get();
  if (!s.exists || s.data().uid !== uid || s.data().deletedAt) throw new AppError(404, 'NOT_FOUND'); // deleted loans are gone for the customer
  return s.data();
}

async function getOwn(uid, loanId) {
  return customerLoan(await ownedLoan(uid, loanId));
}

async function listOwn(uid) {
  const snap = await db().collection('loans').where('uid', '==', uid).orderBy('createdAt', 'desc').limit(20).get();
  return { loans: snap.docs.filter((d) => !d.data().deletedAt).map((d) => customerLoan(d.data())) };
}

async function timelineOwn(uid, loanId) {
  await ownedLoan(uid, loanId);
  const snap = await db().collection(`loan_timeline/${loanId}/events`).orderBy('at', 'asc').limit(200).get();
  return { events: snap.docs.map((d) => { const e = d.data(); return { type: e.type, title: e.title, at: e.at.toDate().toISOString() }; }) };
}

async function cancel(uid, loanId) {
  return db().runTransaction(async (tx) => {
    const [snap, lp] = await Promise.all([tx.get(loanRef(loanId)), lending.read(tx, uid)]);
    if (!snap.exists || snap.data().uid !== uid) throw new AppError(404, 'NOT_FOUND');
    const loan = snap.data();
    if (loan.status === 'CANCELLED') return customerLoan(loan); // idempotent
    if (loan.checklist.agreementSigned || !['UNDER_REVIEW', 'APPROVED'].includes(loan.status)) throw new AppError(409, 'CANNOT_CANCEL');
    const now = new Date();
    const status = fsm.assert(loan.status, 'cancel');
    bump(tx, loanRef(loanId), loan, { status, cancelledAt: now, ...terminalFields(now) });
    lending.release(tx, lp, { now });
    timeline(tx, loanId, 'cancelled', 'Application cancelled', now);
    audit(tx, { type: 'loan_cancelled', uid, meta: { loanId, from: loan.status } });
    return customerLoan({ ...loan, status, version: loan.version + 1, updatedAt: now });
  });
}

module.exports = { quote, apply, getOwn, listOwn, timelineOwn, cancel, priceFor, ownedLoan };
