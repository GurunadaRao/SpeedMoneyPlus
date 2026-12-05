// Numbers and alerts for the admin console's navigation badges, home overview and notification bell.
//   overview()      → counts per loan status plus the queues that need a person (all cheap count queries)
//   notifications() → the shared admin inbox (written by the loan services as things happen), newest first
const { z } = require('zod');
const { db } = require('../config/firebase');
const config = require('../config');
const { AppError } = require('../errors');
const { dto } = require('../security/dto');
const { ID } = require('./common');

const STATUSES = ['UNDER_REVIEW', 'APPROVED', 'ACTIVE', 'CLOSED', 'REJECTED', 'CANCELLED'];
const loans = () => db().collection('loans');
const count = async (query) => (await query.count().get()).data().count;

async function overview() {
  const [byStatusCounts, awaitingReview, bankToVerify, readyForPayout, overdue] = await Promise.all([
    Promise.all(STATUSES.map((s) => count(loans().where('status', '==', s)))),
    count(loans().where('status', '==', 'UNDER_REVIEW').where('checklist.documentsSubmitted', '==', true)),
    count(loans().where('status', '==', 'APPROVED').where('checklist.bankSubmitted', '==', true).where('checklist.bankVerified', '==', false)),
    count(loans().where('status', '==', 'APPROVED').where('checklist.bankVerified', '==', true).where('checklist.agreementSigned', '==', true)),
    count(loans().where('status', '==', 'ACTIVE').where('summary.overdue', '==', true)),
  ]);
  return {
    byStatus: Object.fromEntries(STATUSES.map((s, i) => [s, byStatusCounts[i]])),
    awaitingReview, // submitted documents, waiting for a decision
    bankToVerify, // approved, bank details submitted, not yet verified
    readyForPayout, // approved, bank verified and agreement signed
    overdue,
    policy: { payoutSeparation: config.payoutSeparation }, // lets the console hide a confirm button the server would refuse
  };
}

const view = dto({ id: true, type: true, loanId: true, title: true, body: true, read: true, createdAt: true });

async function notifications() {
  const [snap, unread] = await Promise.all([
    db().collection('admin_inbox').orderBy('createdAt', 'desc').limit(50).get(),
    count(db().collection('admin_inbox').where('read', '==', false)),
  ]);
  return {
    unread,
    notifications: snap.docs.map((d) => {
      const n = d.data();
      return view({ id: d.id, type: n.type, loanId: ID('ln').test(n.requestId || '') ? n.requestId : null, title: n.title, body: n.body, read: n.read === true, createdAt: n.createdAt });
    }),
  };
}

const readSchema = z.object({ ids: z.array(z.string().regex(/^[A-Za-z0-9]{10,40}$/)).min(1).max(50).optional(), all: z.literal(true).optional() }).strict()
  .refine((v) => Boolean(v.ids) !== Boolean(v.all), { message: 'give ids or all' });

// The inbox is one shared team inbox: marking read clears it for everyone.
async function markRead(raw) {
  const b = readSchema.parse(raw);
  const batch = db().batch();
  if (b.all) {
    const snap = await db().collection('admin_inbox').where('read', '==', false).limit(400).get();
    snap.docs.forEach((d) => batch.update(d.ref, { read: true }));
  } else {
    b.ids.forEach((id) => batch.update(db().doc(`admin_inbox/${id}`), { read: true }));
  }
  try { await batch.commit(); } catch (e) { if (e.code === 5) throw new AppError(404, 'NOT_FOUND'); throw e; } // 5 = NOT_FOUND
  return { ok: true };
}

module.exports = { overview, notifications, markRead };
