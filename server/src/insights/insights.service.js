// Phase 4 M6/M7 — numbers and lookups for the admin console. Read-only, aggregate-first, masked identifiers only.
//   customers(query)   searchable customer list           customer(uid)   one customer with their loans
//   kpis()             portfolio + today at a glance       collectionsSeries({from,to})   daily collections by channel
//   audit(query)       searchable audit trail (F14)        auditCsv(query) export of the same rows
const { z } = require('zod');
const { AggregateField } = require('firebase-admin/firestore');
const { db } = require('../config/firebase');
const { AppError } = require('../errors');
const { dto } = require('../security/dto');
const { maskPhone } = require('../security/mask');
const { adminLoanListItem } = require('../loans/dto');
const { ser } = require('../lib/serialize');
const { istDate } = require('../loans/common');
const { toCsv } = require('../lib/csv');

const col = (n) => db().collection(n);
const istMidnight = (day) => new Date(`${day}T00:00:00+05:30`);
const DAY = /^\d{4}-\d{2}-\d{2}$/;
const iso = (v) => (v?.toDate ? v.toDate().toISOString() : v instanceof Date ? v.toISOString() : null);
const maskEmail = (e) => (typeof e === 'string' && e.includes('@') ? `${e[0]}***@${e.split('@')[1]}` : null);

// ── customers ──
const customerItem = (u) => ({
  uid: u.uid, name: [u.firstName, u.lastName].filter(Boolean).join(' ') || null, phoneMasked: u.phone ? maskPhone(u.phone) : null,
  emailMasked: maskEmail(u.email), accountStatus: u.accountStatus ?? null, createdAt: iso(u.createdAt),
});

const ARCHIVED_STATUSES = ['archived', 'erased'];
const OPEN_STATUSES = ['onboarding', 'pending_kyc', 'active', 'suspended', 'abandoned'];
const customersQuery = z.object({
  phone: z.string().regex(/^\d{10}$/).optional(), // exact lookup through the phone index
  status: z.string().regex(/^[a-z_]{3,30}$/).optional(),
  limit: z.coerce.number().int().min(1).max(50).default(20),
  cursor: z.coerce.number().int().positive().optional(),
}).strict();

async function customers(query) {
  const q = customersQuery.parse(query ?? {});
  if (q.phone) {
    const idx = await db().doc(`phone_index/+91${q.phone}`).get(); // the index is keyed E.164, like users.phone
    const u = idx.exists ? (await db().doc(`users/${idx.data().uid}`).get()).data() : null;
    return { customers: u && u.role === 'customer' ? [customerItem(u)] : [], nextCursor: null };
  }
  // Archived customers live behind their own filter (with legacy 'erased' ones); every other view leaves them out.
  const statuses = !q.status ? OPEN_STATUSES : q.status === 'archived' ? ARCHIVED_STATUSES : [q.status];
  let ref = col('users').where('role', '==', 'customer').where('accountStatus', 'in', statuses);
  ref = ref.orderBy('createdAt', 'desc');
  if (q.cursor) ref = ref.startAfter(new Date(q.cursor));
  const docs = (await ref.limit(q.limit + 1).get()).docs;
  const page = docs.slice(0, q.limit);
  return { customers: page.map((d) => customerItem(d.data())), nextCursor: docs.length > q.limit ? page[page.length - 1].data().createdAt.toMillis() : null };
}

async function customer(uid) {
  if (typeof uid !== 'string' || !/^[A-Za-z0-9_-]{6,128}$/.test(uid)) throw new AppError(404, 'NOT_FOUND');
  const u = (await db().doc(`users/${uid}`).get()).data();
  if (!u || u.role !== 'customer') throw new AppError(404, 'NOT_FOUND');
  const loans = (await col('loans').where('uid', '==', uid).orderBy('createdAt', 'desc').limit(50).get()).docs.map((d) => d.data());
  const open = loans.filter((l) => ['UNDER_REVIEW', 'APPROVED', 'ACTIVE'].includes(l.status));
  return {
    customer: customerItem(u),
    profile: dto({ dob: true, gender: true, address: { city: true, state: true, pincode: true } })(u),
    loans: loans.map(adminLoanListItem),
    totals: {
      loans: loans.length, open: open.length,
      outstandingPaise: open.reduce((s, l) => s + (l.summary?.outstandingPaise ?? 0), 0),
      paidPaise: loans.reduce((s, l) => s + (l.summary?.paidPaise ?? 0), 0),
    },
  };
}

// ── KPIs ──
const sumOf = async (query, field) => (await query.aggregate({ total: AggregateField.sum(field) }).get()).data().total ?? 0;
const countOf = async (query) => (await query.count().get()).data().count;
const LIVE = ['ACTIVE', 'CLOSED'];

async function kpis(now = new Date()) {
  const loans = col('loans');
  const active = loans.where('status', '==', 'ACTIVE');
  const overdue = active.where('summary.overdue', '==', true);
  const today = istMidnight(istDate(now));
  const [activeCount, disbursedPaise, outstandingPaise, collectedPaise, overdueCount, overdueOutstandingPaise, todayPays, newToday, awaitingReview, cashInHandPaise, pendingHandovers, agentCount, latestPays] = await Promise.all([
    countOf(active),
    sumOf(loans.where('status', 'in', LIVE), 'terms.principalPaise'),
    sumOf(active, 'summary.outstandingPaise'),
    sumOf(loans.where('status', 'in', LIVE), 'summary.paidPaise'),
    countOf(overdue),
    sumOf(overdue, 'summary.outstandingPaise'),
    col('loan_payments').where('createdAt', '>=', today).limit(5000).get(),
    countOf(loans.where('createdAt', '>=', today)),
    countOf(loans.where('status', '==', 'UNDER_REVIEW').where('checklist.documentsSubmitted', '==', true)),
    sumOf(col('agents'), 'cashInHandPaise'),
    countOf(col('cash_handovers').where('status', '==', 'submitted')),
    countOf(col('agents').where('status', '==', 'active')),
    col('loan_payments').orderBy('createdAt', 'desc').limit(20).get(), // the dashboard's live repayment stream
  ]);
  const pays = todayPays.docs.map((d) => d.data()).filter((p) => p.status === 'completed');
  const byChannel = {};
  for (const p of pays) byChannel[p.channel] = (byChannel[p.channel] ?? 0) + p.amountPaise;
  return {
    asOf: now.toISOString(),
    portfolio: {
      activeLoans: activeCount, disbursedPaise, outstandingPaise, collectedPaise, overdueLoans: overdueCount, overdueOutstandingPaise,
      parBps: outstandingPaise ? Math.round((overdueOutstandingPaise * 10000) / outstandingPaise) : 0, // portfolio at risk, basis points
    },
    today: { newApplications: newToday, awaitingReview, payments: pays.length, collectedPaise: pays.reduce((s, p) => s + p.amountPaise, 0), byChannel },
    field: { activeAgents: agentCount, cashInHandPaise, pendingHandovers },
    // No customer personal data: the loan reference, amount, channel, receipt and time are enough to follow money in.
    recentPayments: latestPays.docs.map((d) => d.data()).filter((p) => p.status === 'completed').slice(0, 8).map((p) => ({
      paymentId: p.paymentId, loanId: p.loanId, amountPaise: p.amountPaise, channel: p.channel, receiptNo: p.receiptNo ?? null,
      at: p.createdAt?.toDate ? p.createdAt.toDate().toISOString() : null,
    })),
  };
}

const seriesQuery = z.object({ from: z.string().regex(DAY), to: z.string().regex(DAY) }).strict()
  .refine((v) => v.from <= v.to && (istMidnight(v.to) - istMidnight(v.from)) / 864e5 <= 92, { message: 'from..to must be at most 93 days' });

// Daily totals by channel over [from, to] (India dates, inclusive). Days with no payments appear as zeros.
async function collectionsSeries(query) {
  const q = seriesQuery.parse(query ?? {});
  const snap = await col('loan_payments').where('createdAt', '>=', istMidnight(q.from)).where('createdAt', '<', new Date(istMidnight(q.to).getTime() + 864e5)).limit(10000).get();
  const days = new Map();
  for (let t = istMidnight(q.from).getTime(); t <= istMidnight(q.to).getTime(); t += 864e5) {
    const date = istDate(new Date(t + 3600e3));
    days.set(date, { date, totalPaise: 0, count: 0, byChannel: {} });
  }
  for (const d of snap.docs) {
    const p = d.data();
    if (p.status !== 'completed') continue;
    const row = days.get(istDate(p.createdAt.toDate()));
    if (!row) continue;
    row.totalPaise += p.amountPaise; row.count += 1; row.byChannel[p.channel] = (row.byChannel[p.channel] ?? 0) + p.amountPaise;
  }
  return { series: [...days.values()] };
}

// ── audit trail ──
const auditQuery = z.object({
  type: z.string().regex(/^[a-z_]{3,60}$/).optional(),
  uid: z.string().regex(/^[A-Za-z0-9_-]{2,128}$/).optional(), // who did it
  from: z.string().regex(DAY).optional(), to: z.string().regex(DAY).optional(),
  limit: z.coerce.number().int().min(1).max(200).default(50),
  cursor: z.coerce.number().int().positive().optional(),
}).strict().refine((v) => !(v.type && v.uid), { message: 'filter by type or by uid, not both' });

// meta was redacted when written; ser() only turns timestamps into ISO strings.
const auditView = (e) => ({ id: e.id, type: e.type, uid: e.uid ?? null, meta: ser(e.meta ?? {}), at: iso(e.at) });

async function auditRows(q, max) {
  let ref = col('audit_events');
  if (q.type) ref = ref.where('type', '==', q.type);
  if (q.uid) ref = ref.where('uid', '==', q.uid);
  if (q.from) ref = ref.where('at', '>=', istMidnight(q.from));
  if (q.to) ref = ref.where('at', '<', new Date(istMidnight(q.to).getTime() + 864e5));
  ref = ref.orderBy('at', 'desc');
  if (q.cursor) ref = ref.startAfter(new Date(q.cursor));
  return (await ref.limit(max).get()).docs;
}

async function audit(query) {
  const q = auditQuery.parse(query ?? {});
  const docs = await auditRows(q, q.limit + 1);
  const page = docs.slice(0, q.limit);
  return {
    events: page.map((d) => auditView({ id: d.id, ...d.data() })),
    nextCursor: docs.length > q.limit ? page[page.length - 1].data().at.toMillis() : null,
  };
}

async function auditCsv(query) {
  const q = auditQuery.parse({ ...(query ?? {}), limit: 1 });
  const rows = (await auditRows(q, 2000)).map((d) => ({ id: d.id, ...d.data() }));
  return toCsv(rows, [{ header: 'at', key: 'at' }, { header: 'type', key: 'type' }, { header: 'actor', key: 'uid' }, { header: 'details', key: 'meta' }, { header: 'id', key: 'id' }]);
}

module.exports = { customers, customer, kpis, collectionsSeries, audit, auditCsv };
