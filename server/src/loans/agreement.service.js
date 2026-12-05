// Key Facts Statement (KFS) and OTP e-sign.
//   loan_agreements/{loanId} = { loanId, uid, kfs, kfsHash, generatedAt, signedAt|null, consent|null, otpProofHash|null }
// The customer signs a specific document: the OTP step must quote the hash of the KFS they were shown, and the hash is
// recomputed from the loan at signing time. Once signed, the agreement is frozen and never regenerated.
const { z } = require('zod');
const { db } = require('../config/firebase');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { notifyAdmins, notifyCustomer } = require('../lib/notify');
const { bump } = require('../lib/versioned');
const { otp, proofId, toMsg91Identifier } = require('../lib/validators');
const { hashBody } = require('../lib/idempotency');
const proofs = require('../auth/proof.service');
const { dto } = require('../security/dto');
const { loanRef, timeline, sha256, istDate } = require('./common');
const documents = require('../documents/document.service');
const { sanctionBlocks } = require('../documents/sanction');
const { ownedLoan } = require('./application.service');
const ops = require('../ops/ops.service');

const TYPE = 'esign';
const agreementRef = (loanId) => db().doc(`loan_agreements/${loanId}`);
const hashField = z.string().regex(/^[a-f0-9]{64}$/);

const startSchema = z.object({ kfsHash: hashField }).strict();
const verifySchema = z.object({ kfsHash: hashField, proofId, otp }).strict();
const emiStartSchema = z.object({ start: z.enum(['this_month', 'next_month']) }).strict();

const ordinal = (n) => `${n}${n % 100 >= 11 && n % 100 <= 13 ? 'th' : ({ 1: 'st', 2: 'nd', 3: 'rd' }[n % 10] || 'th')}`;

// The first-EMI rule in words, as signed. `plan` = { start, days } (null: loans from before EMI days existed).
function firstDueRule(plan) {
  if (!plan) return 'One instalment period after the disbursement date, on the same day of the month (or every 15 days for biweekly).';
  const [a, b] = plan.days;
  if (b === undefined) {
    const when = plan.start === 'this_month'
      ? `the ${ordinal(a)} of the month the money is paid out, if it is paid out before the ${ordinal(a)}; otherwise the ${ordinal(a)} of the next month`
      : `the ${ordinal(a)} of the month after the money is paid out`;
    return `EMIs are due on the ${ordinal(a)} of every month. First EMI: ${when}.`;
  }
  const when = plan.start === 'this_month'
    ? `the next of these days after the money is paid out, in the same month; if both have passed, the ${ordinal(a)} of the next month`
    : `the ${ordinal(a)} of the month after the money is paid out`;
  return `EMIs are due twice a month, on the ${ordinal(a)} and the ${ordinal(b)}. First EMI: ${when}.`;
}
const planDays = (policy, frequency) => (frequency === 'biweekly' ? [...policy.emiDates.biweeklyDays] : [policy.emiDates.monthlyDay]);

const kfsView = dto({
  loanId: true, product: { title: true }, borrower: { name: true },
  terms: { principalPaise: true, tenureMonths: true, flatRateBps: true, frequency: true },
  quote: { principalPaise: true, interestPaise: true, totalPayablePaise: true, instalments: [true], charges: [{ code: true, label: true, amountPaise: true }], chargesPaise: true, netDisbursalPaise: true, aprPercent: true },
  repayment: { instalmentCount: true, firstDueRule: true, emiPlan: { start: true, days: [true] } },
  nominee: { name: true, relationship: true, phoneMasked: true },
  referral: { phoneMasked: true },
  bank: { holderName: true, ifsc: true, accountMasked: true },
  sanctionedOn: true,
  policy: {
    lateFee: { enabled: true, graceDays: true, feePaise: true },
    foreclosure: { enabled: true, feeBps: true, rebateBps: true, minPaidInstalments: true },
    coolingOff: { enabled: true, days: true },
    bounceFeePaise: true,
  },
  officer: { name: true, email: true, phone: true, address: true, hours: true },
});

// The charges and rights the sanction letter discloses, copied from the lending policy as it is when the KFS is built
// (so the customer signs exactly these), plus the grievance officer staff have set (null: the company default).
async function kfsContext() {
  const [p, cfg] = await Promise.all([ops.lendingPolicy(), ops.publicConfig()]);
  const o = cfg.grievanceOfficer;
  return {
    policy: {
      lateFee: { enabled: p.lateFee.enabled, graceDays: p.lateFee.graceDays, feePaise: Math.min(p.lateFee.flatPaise, p.lateFee.capPaise) },
      foreclosure: { enabled: p.prepayment.enabled, feeBps: p.prepayment.feeBps, rebateBps: p.prepayment.rebateBps, minPaidInstalments: p.prepayment.minPaidInstalments },
      coolingOff: { enabled: p.coolingOff.enabled, days: p.coolingOff.days },
      bounceFeePaise: p.nach.bounceFeePaise,
    },
    officer: o ? { name: o.name, email: o.email, phone: o.phone, address: o.address, hours: o.hours ?? null } : null,
  };
}
const decidedOn = (loan) => { const d = loan.review?.decidedAt; return d ? istDate(d.toDate ? d.toDate() : new Date(d)) : null; };

// Everything the customer agrees to, taken from the loan (not from the client). `generatedAt` is kept out of the hash.
function buildKfs(loan, user, ctx) {
  return {
    loanId: loan.loanId, product: { title: loan.product.title },
    borrower: { name: `${user.firstName || ''} ${user.lastName || ''}`.trim() },
    terms: loan.terms, quote: loan.quote,
    repayment: {
      instalmentCount: loan.quote.instalments.length,
      firstDueRule: firstDueRule(loan.emiPlan ?? null),
      emiPlan: loan.emiPlan ? { start: loan.emiPlan.start, days: loan.emiPlan.days } : null,
    },
    nominee: { name: loan.nominee.name, relationship: loan.nominee.relationship, phoneMasked: loan.nominee.phoneMasked },
    referral: loan.referral ? { phoneMasked: loan.referral.phoneMasked } : null,
    bank: loan.bank ? { holderName: loan.bank.holderName, ifsc: loan.bank.ifsc, accountMasked: loan.bank.accountMasked } : null,
    sanctionedOn: decidedOn(loan), policy: ctx.policy, officer: ctx.officer,
  };
}

function assertReady(loan) {
  if (loan.status !== 'APPROVED') throw new AppError(409, 'KFS_NOT_READY');
  if (!loan.checklist.kycVerified || !loan.checklist.bankVerified) throw new AppError(409, 'KFS_NOT_READY');
}

const loadUser = async (uid) => (await db().doc(`users/${uid}`).get()).data() || {};

async function currentKfs(uid, loanId) {
  const loan = await ownedLoan(uid, loanId);
  const signed = await agreementRef(loanId).get();
  if (signed.exists && signed.data().signedAt) return { loan, user: null, signed: signed.data() }; // frozen
  assertReady(loan);
  const [user, ctx] = await Promise.all([loadUser(uid), kfsContext()]);
  const kfs = buildKfs(loan, user, ctx);
  return { loan, user, ctx, kfs, kfsHash: hashBody(kfs), signed: null };
}

// The signed view: the key facts as frozen and the sanction letter exactly as printed in the PDF.
const signedView = (a) => ({ kfs: kfsView(a.kfs), kfsHash: a.kfsHash, signed: true, signedAt: a.signedAt.toDate().toISOString(), sanction: sanctionBlocks(a.kfs, { signedAt: a.signedAt }) });

async function getKfs(uid, loanId) {
  const cur = await currentKfs(uid, loanId);
  if (cur.signed) return signedView(cur.signed);
  // The draft is rewritten in a transaction that refuses to touch an agreement signed in the meantime (a plain set()
  // here could overwrite a signature committed between the read above and this write).
  const nowSigned = await db().runTransaction(async (tx) => {
    const snap = await tx.get(agreementRef(loanId));
    if (snap.exists && snap.data().signedAt) return snap.data();
    tx.set(agreementRef(loanId), { loanId, uid, kfs: cur.kfs, kfsHash: cur.kfsHash, generatedAt: new Date(), signedAt: null, consent: null, otpProofHash: null });
    return null;
  });
  if (nowSigned) return signedView(nowSigned);
  // Before signing the customer picks when EMIs start; these are the office's EMI days for this loan's frequency.
  const frequency = cur.loan.terms.frequency;
  const emiChoice = { frequency, days: cur.loan.emiPlan?.days ?? planDays(await ops.lendingPolicy(), frequency), selected: cur.loan.emiPlan?.start ?? null };
  return { kfs: kfsView(cur.kfs), kfsHash: cur.kfsHash, signed: false, emiChoice, sanction: sanctionBlocks(cur.kfs) };
}

// "Start my EMIs this month / next month" — chosen before signing, together with the office's EMI day(s) as they are
// now. It becomes part of the Key Facts (so the hash changes and the customer signs exactly this) and is frozen at signing.
async function chooseEmiStart(uid, loanId, raw) {
  const { start } = emiStartSchema.parse(raw);
  const policy = await ops.lendingPolicy();
  await db().runTransaction(async (tx) => {
    const [snap, ag] = await Promise.all([tx.get(loanRef(loanId)), tx.get(agreementRef(loanId))]);
    const loan = snap.data();
    if (!snap.exists || loan.uid !== uid || loan.deletedAt) throw new AppError(404, 'NOT_FOUND');
    assertReady(loan);
    if (ag.exists && ag.data().signedAt) throw new AppError(409, 'ALREADY_SIGNED');
    const frequency = loan.terms.frequency;
    const now = new Date();
    bump(tx, loanRef(loanId), loan, { emiPlan: { start, days: planDays(policy, frequency), frequency, chosenAt: now } }, { now });
    audit(tx, { type: 'emi_start_chosen', uid, meta: { loanId, start } });
  });
  return getKfs(uid, loanId);
}

async function startEsign(uid, loanId, raw) {
  const b = startSchema.parse(raw);
  const cur = await currentKfs(uid, loanId);
  if (cur.signed) throw new AppError(409, 'ALREADY_SIGNED');
  if (!cur.loan.emiPlan) throw new AppError(409, 'EMI_START_REQUIRED'); // the schedule rule must be part of what is signed
  if (b.kfsHash !== cur.kfsHash) throw new AppError(409, 'KFS_CHANGED'); // what they saw is no longer what the loan says
  const phone = cur.user.phone;
  return { proofId: await proofs.start({ type: TYPE, subject: phone, identifier: toMsg91Identifier(phone), uid }) };
}

async function verifyEsign(uid, loanId, raw, ctx = {}) {
  const b = verifySchema.parse(raw);
  const cur = await currentKfs(uid, loanId);
  if (cur.signed) { // idempotent: a second call after success reports the same result
    if (cur.signed.kfsHash !== b.kfsHash) throw new AppError(409, 'ALREADY_SIGNED');
    return { signed: true, signedAt: cur.signed.signedAt.toDate().toISOString() };
  }
  if (b.kfsHash !== cur.kfsHash) throw new AppError(409, 'KFS_CHANGED');
  await proofs.verify(b.proofId, b.otp, { type: TYPE, uid });

  return db().runTransaction(async (tx) => {
    const [loanSnap, agSnap, proofSnap] = await Promise.all([tx.get(loanRef(loanId)), tx.get(agreementRef(loanId)), tx.get(proofs.ref(b.proofId))]);
    const loan = loanSnap.data();
    if (!loanSnap.exists || loan.uid !== uid) throw new AppError(404, 'NOT_FOUND');
    assertReady(loan);
    if (agSnap.exists && agSnap.data().signedAt) throw new AppError(409, 'ALREADY_SIGNED');
    if (!agSnap.exists || agSnap.data().kfsHash !== b.kfsHash || hashBody(buildKfs(loan, cur.user, cur.ctx)) !== b.kfsHash) throw new AppError(409, 'KFS_CHANGED');
    proofs.assertUsable(proofSnap, { type: TYPE, uid }); // verified, unexpired, not yet used
    const now = new Date();
    proofs.markConsumed(tx, b.proofId);
    tx.update(agreementRef(loanId), { signedAt: now, consent: { ip: ctx.ip || null, userAgent: String(ctx.userAgent || '').slice(0, 200) || null, at: now }, otpProofHash: sha256(b.proofId) });
    const { patch: docPatch } = documents.enqueue(tx, loan, [{ type: 'sanction_letter' }], now); // the signed KFS + sanction letter as a PDF
    bump(tx, loanRef(loanId), loan, { 'checklist.agreementSigned': true, ...docPatch }, { now });
    timeline(tx, loanId, 'agreement_signed', 'Sanction letter signed', now);
    audit(tx, { type: 'esign_completed', uid, meta: { loanId, kfsHash: b.kfsHash } });
    notifyAdmins(tx, { type: 'esign_completed', requestId: loanId, title: 'Sanction letter signed', body: 'A loan is ready for disbursement.' });
    notifyCustomer(tx, uid, { type: 'esign_completed', requestId: loanId, title: 'Sanction letter signed', body: 'Your sanction letter is signed. We will send the money to your bank account next.' });
    return { signed: true, signedAt: now.toISOString() };
  });
}

module.exports = { getKfs, chooseEmiStart, startEsign, verifyEsign, buildKfs, firstDueRule };
