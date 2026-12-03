// Referral rewards (E8): the person whose mobile number a customer gave as referrer earns a reward once the referred loan is
// repaying. Reward money is paid by staff (bank transfer); this module only decides and records who is owed what.
//   referrals/{ref_…}.rewardState   open (loan attached, reward not yet decided) → accrued | void   (set when the loan is attached)
//   referral_rewards/{rwd_…} = { rwdId, referralId, loanId, referredUid, referrerUid|null, amountPaise,
//                                status: pending | no_account | capped | rejected | paid, reason, payoutReference, createdAt, paidAt }
// rwdId is derived from the referral id, so the daily job can never create two rewards for one referral.
// Policy (lendingPolicy.referralReward): off by default; amount, instalments that must be paid, cap per referrer per month.
const crypto = require('node:crypto');
const { z } = require('zod');
const { db } = require('../config/firebase');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { notifyCustomer } = require('../lib/notify');
const { dto } = require('../security/dto');
const { maskPhone } = require('../security/mask');
const ops = require('../ops/ops.service');
const referrals = require('./referral.service');
const payments = require('./payments.service');
const { ID, istDate } = require('./common');

const rewards = () => db().collection('referral_rewards');
const rwdIdFor = (referralId) => `rwd_${crypto.createHash('sha256').update(referralId).digest('hex').slice(0, 24)}`;
const view = dto({ rwdId: true, referralId: true, loanId: true, amountPaise: true, status: true, reason: true, referrerPhoneMasked: true, payoutReference: true, createdAt: true, paidAt: true });
const ownView = dto({ rwdId: true, amountPaise: true, status: true, createdAt: true, paidAt: true });

// Decide one open referral. Returns 'accrued' | 'void' | 'waiting'.
async function settleOne(referralDoc, policy, now) {
  const r = referralDoc.data();
  const loan = (await db().doc(`loans/${r.referredLoanId}`).get()).data();
  if (!loan || ['REJECTED', 'CANCELLED'].includes(loan.status)) {
    await referralDoc.ref.update({ rewardState: 'void', updatedAt: now });
    return 'void';
  }
  if (!['ACTIVE', 'CLOSED'].includes(loan.status)) return 'waiting';
  const insts = (await payments.installmentsOf(loan.loanId).get()).docs.map((d) => d.data());
  const paid = insts.filter((i) => i.duePaise > 0 && i.paidPaise >= i.duePaise).length;
  if (paid < policy.minPaidInstalments && loan.status !== 'CLOSED') return 'waiting';

  const phone = referrals.referralPhone(r);
  const idx = await db().doc(`phone_index/${phone}`).get();
  const referrerUid = idx.exists ? idx.data().uid : null;
  const monthStart = new Date(`${istDate(now).slice(0, 7)}-01T00:00:00+05:30`);
  const used = referrerUid
    ? (await rewards().where('referrerUid', '==', referrerUid).where('createdAt', '>=', monthStart).get()).docs.filter((d) => ['pending', 'paid'].includes(d.data().status)).length
    : 0;
  const status = referrerUid === loan.uid ? 'rejected' : !referrerUid ? 'no_account' : used >= policy.maxPerReferrerPerMonth ? 'capped' : 'pending';

  await db().runTransaction(async (tx) => {
    const rid = rwdIdFor(r.referralId);
    const [ref, rw] = await Promise.all([tx.get(referralDoc.ref), tx.get(rewards().doc(rid))]);
    if (ref.data().rewardState !== 'open') return;
    if (!rw.exists) {
      tx.create(rewards().doc(rid), {
        rwdId: rid, referralId: r.referralId, loanId: loan.loanId, referredUid: loan.uid, referrerUid, referrerPhoneMasked: maskPhone(phone), amountPaise: policy.amountPaise, status,
        ...(status === 'rejected' ? { reason: 'SELF_REFERRAL' } : {}), createdAt: now,
      });
      if (status === 'pending') notifyCustomer(tx, referrerUid, { type: 'reward_earned', requestId: rid, title: 'You earned a reward', body: 'A friend you referred is repaying their loan. Your reward is on its way.' });
      audit(tx, { type: 'referral_reward_created', uid: 'reward-job', meta: { rwdId: rid, status } });
    }
    tx.update(referralDoc.ref, { rewardState: 'accrued', updatedAt: now });
  });
  return 'accrued';
}

// Daily job: returns how many rewards were decided.
async function accrue(now = new Date()) {
  const policy = (await ops.lendingPolicy()).referralReward;
  if (!policy.enabled) return 0;
  const snap = await db().collection('referrals').where('rewardState', '==', 'open').limit(200).get();
  let n = 0;
  for (const d of snap.docs) {
    // one unreadable referral must not stall the rest of the batch
    try { if ((await settleOne(d, policy, now)) === 'accrued') n += 1; } catch (e) { console.error('reward accrual skipped', d.id, e.code || e.message); }
  }
  return n;
}

async function list(query) {
  const q = z.object({ status: z.enum(['pending', 'no_account', 'capped', 'rejected', 'paid']).optional() }).strict().parse(query ?? {});
  let ref = rewards();
  if (q.status) ref = ref.where('status', '==', q.status);
  return { rewards: (await ref.orderBy('createdAt', 'desc').limit(100).get()).docs.map((d) => view(d.data())) };
}

const decideSchema = z.discriminatedUnion('action', [
  z.object({ action: z.literal('pay'), reference: payments.referenceSchema }).strict(),
  z.object({ action: z.literal('reject'), reason: z.string().trim().min(5).max(300) }).strict(),
]);

async function decide(adminId, rwdId, raw) {
  if (typeof rwdId !== 'string' || !ID('rwd').test(rwdId)) throw new AppError(404, 'NOT_FOUND');
  const b = decideSchema.parse(raw);
  return db().runTransaction(async (tx) => {
    const ref = rewards().doc(rwdId);
    const refKey = b.action === 'pay' ? db().doc(`reward_payout_refs/${crypto.createHash('sha256').update(b.reference).digest('hex').slice(0, 40)}`) : null;
    const [s, k] = await Promise.all([tx.get(ref), refKey ? tx.get(refKey) : null]);
    if (!s.exists) throw new AppError(404, 'NOT_FOUND');
    const rw = s.data();
    if (rw.status !== 'pending') throw new AppError(409, 'NOT_PENDING');
    const now = new Date();
    if (b.action === 'reject') {
      tx.update(ref, { status: 'rejected', reason: b.reason, decidedBy: adminId, decidedAt: now });
    } else {
      if (k.exists) throw new AppError(409, 'DUPLICATE_PAYOUT');
      tx.update(ref, { status: 'paid', payoutReference: b.reference, paidBy: adminId, paidAt: now });
      tx.create(refKey, { rwdId, at: now });
      notifyCustomer(tx, rw.referrerUid, { type: 'reward_paid', requestId: rwdId, title: 'Reward paid', body: 'Your referral reward was sent to your bank account.' });
    }
    audit(tx, { type: `referral_reward_${b.action === 'pay' ? 'paid' : 'rejected'}`, uid: adminId, meta: { rwdId, amountPaise: rw.amountPaise } });
    return { rwdId, status: b.action === 'pay' ? 'paid' : 'rejected' };
  });
}

async function listOwn(uid) {
  const docs = (await rewards().where('referrerUid', '==', uid).orderBy('createdAt', 'desc').limit(100).get()).docs.map((d) => d.data()).filter((r) => ['pending', 'paid'].includes(r.status));
  const sum = (status) => docs.filter((r) => r.status === status).reduce((s, r) => s + r.amountPaise, 0);
  return { rewards: docs.map(ownView), totals: { pendingPaise: sum('pending'), paidPaise: sum('paid') } };
}

module.exports = { accrue, list, decide, listOwn, rwdIdFor };
