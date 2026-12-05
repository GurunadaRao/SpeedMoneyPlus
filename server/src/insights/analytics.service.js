// Admin Analytics, step 1 of docs/analytics-plan.md: money out vs money in over a chosen period (India dates), optionally
// for one product. Read-only; amounts and counts only, no personal data.
//   overview({ from, to, productId? }) → {
//     range, previousRange, bucket: day|week|month,
//     out:  { loansDisbursed, principalPaise, netPaidPaise, chargesPaise, avgTicketPaise },  (+ previous)
//     in:   { collectedPaise, payments, byChannel{}, interestPaise, principalPaise },         (+ previous)
//     dues: { duePaise, paidPaise, efficiencyBps|null }   instalments due in the period up to today
//     book: { activeLoans, outstandingPaise, overdueLoans, overdueOutstandingPaise, parBps, upcoming7Paise, upcoming30Paise }
//     series: [{ start, netPaidPaise, collectedPaise }], byProduct: [{ productId, title, … }] }
// "Amount given" = net paid to the customer (principal minus upfront charges); principal is shown alongside.
// Interest vs principal collected is an estimate: flat-rate instalments carry interest in the loan's own proportion.
const { z } = require('zod');
const { db } = require('../config/firebase');
const { istDate } = require('../loans/common');

const DAY = /^\d{4}-\d{2}-\d{2}$/;
const DAY_MS = 864e5;
const istMidnight = (day) => new Date(`${day}T00:00:00+05:30`);
const toDate = (t) => (t?.toDate ? t.toDate() : t instanceof Date ? t : null);
const addDays = (day, n) => istDate(new Date(istMidnight(day).getTime() + n * DAY_MS + 3600e3));

const query = z.object({
  from: z.string().regex(DAY),
  to: z.string().regex(DAY),
  productId: z.string().regex(/^lp_[a-f0-9]{24}$/).optional(),
}).strict().refine((v) => v.from <= v.to && (istMidnight(v.to) - istMidnight(v.from)) / DAY_MS < 366, { message: 'from..to must be at most 366 days' });

const bucketOf = (days) => (days <= 31 ? 'day' : days <= 120 ? 'week' : 'month');

// Bucket keys for [from, to]: every day, every 7 days from `from`, or every calendar month. Empty ones stay at zero.
function buckets(from, to, kind) {
  const keys = [];
  if (kind === 'month') {
    for (let m = from.slice(0, 7); m <= to.slice(0, 7);) {
      keys.push(`${m}-01`);
      const [y, mo] = m.split('-').map(Number);
      m = mo === 12 ? `${y + 1}-01` : `${y}-${String(mo + 1).padStart(2, '0')}`;
    }
    return keys;
  }
  for (let d = from; d <= to; d = addDays(d, kind === 'week' ? 7 : 1)) keys.push(d);
  return keys;
}
function keyFor(day, from, kind) {
  if (kind === 'day') return day;
  if (kind === 'month') return `${day.slice(0, 7)}-01`;
  return addDays(from, Math.floor((istMidnight(day) - istMidnight(from)) / DAY_MS / 7) * 7);
}

const sum = (xs, f) => xs.reduce((s, x) => s + (f(x) || 0), 0);

function outOf(disbursed) {
  const n = disbursed.length;
  const principalPaise = sum(disbursed, (l) => l.terms?.principalPaise);
  const netPaidPaise = sum(disbursed, (l) => l.disbursement?.amountPaise);
  return { loansDisbursed: n, principalPaise, netPaidPaise, chargesPaise: principalPaise - netPaidPaise, avgTicketPaise: n ? Math.round(principalPaise / n) : 0 };
}

function inOf(pays, loanById) {
  const byChannel = {};
  let interestPaise = 0;
  for (const p of pays) {
    byChannel[p.channel] = (byChannel[p.channel] ?? 0) + p.amountPaise;
    const q = loanById.get(p.loanId)?.quote;
    if (q?.totalPayablePaise) interestPaise += Math.round((p.amountPaise * (q.interestPaise ?? 0)) / q.totalPayablePaise);
  }
  const collectedPaise = sum(pays, (p) => p.amountPaise);
  return { collectedPaise, payments: pays.length, byChannel, interestPaise, principalPaise: collectedPaise - interestPaise };
}

// Instalments due on [fromDay, toDay] (inclusive) of the loans in scope.
async function instalmentsDue(fromDay, toDay, loanIds) {
  if (fromDay > toDay) return [];
  const snap = await db().collectionGroup('installments').where('dueDate', '>=', fromDay).where('dueDate', '<=', toDay).get();
  return snap.docs.filter((d) => loanIds.has(d.ref.parent.parent.id)).map((d) => d.data());
}

async function overview(raw, now = new Date()) {
  const q = query.parse(raw ?? {});
  const today = istDate(now);
  const days = Math.round((istMidnight(q.to) - istMidnight(q.from)) / DAY_MS) + 1;
  const start = istMidnight(q.from);
  const end = new Date(istMidnight(q.to).getTime() + DAY_MS);
  const prevStart = new Date(start.getTime() - days * DAY_MS);
  const prevFrom = istDate(new Date(prevStart.getTime() + 3600e3));
  const kind = bucketOf(days);

  // ponytail: reads every loan and the period's payments on each request; fine for thousands of loans. At scale, add a
  // nightly analytics_daily/{date} snapshot (next to the accounting snapshot job) and read those for past days.
  const [loanSnap, paySnap, productSnap] = await Promise.all([
    db().collection('loans').get(),
    db().collection('loan_payments').where('createdAt', '>=', prevStart).where('createdAt', '<', end).get(),
    db().collection('loan_products').get(),
  ]);
  const loans = loanSnap.docs.map((d) => d.data()).filter((l) => !l.deletedAt && (!q.productId || l.product?.productId === q.productId));
  const loanById = new Map(loans.map((l) => [l.loanId, l]));
  const titles = new Map(productSnap.docs.map((d) => [d.id, d.data().title]));

  const disbursedIn = (a, b) => loans.filter((l) => { const t = toDate(l.disbursement?.disbursedAt); return t && t >= a && t < b; });
  const pays = paySnap.docs.map((d) => d.data()).filter((p) => p.status === 'completed' && loanById.has(p.loanId));
  const paidIn = (a, b) => pays.filter((p) => { const t = toDate(p.createdAt); return t >= a && t < b; });
  const nowOut = disbursedIn(start, end);
  const nowPays = paidIn(start, end);

  const liveIds = new Set(loans.filter((l) => l.disbursement?.disbursedAt).map((l) => l.loanId));
  const activeIds = new Set(loans.filter((l) => l.status === 'ACTIVE').map((l) => l.loanId));
  const [due, upcoming] = await Promise.all([
    instalmentsDue(q.from, q.to < today ? q.to : today, liveIds), // only what has fallen due
    instalmentsDue(addDays(today, 1), addDays(today, 30), activeIds),
  ]);
  const duePaise = sum(due, (i) => i.duePaise);
  const paidPaise = sum(due, (i) => Math.min(i.paidPaise, i.duePaise));
  const left = (i) => Math.max(0, i.duePaise - i.paidPaise);
  const in7 = addDays(today, 7);

  const active = loans.filter((l) => l.status === 'ACTIVE');
  const outstandingPaise = sum(active, (l) => l.summary?.outstandingPaise);
  const overdue = active.filter((l) => l.summary?.overdue);
  const overdueOutstandingPaise = sum(overdue, (l) => l.summary?.outstandingPaise);

  const series = new Map(buckets(q.from, q.to, kind).map((k) => [k, { start: k, netPaidPaise: 0, collectedPaise: 0 }]));
  for (const l of nowOut) series.get(keyFor(istDate(toDate(l.disbursement.disbursedAt)), q.from, kind)).netPaidPaise += l.disbursement.amountPaise ?? 0;
  for (const p of nowPays) series.get(keyFor(istDate(toDate(p.createdAt)), q.from, kind)).collectedPaise += p.amountPaise;

  const byProduct = new Map();
  const row = (id) => byProduct.get(id) ?? byProduct.set(id, { productId: id, title: titles.get(id) ?? 'Product', loansDisbursed: 0, netPaidPaise: 0, collectedPaise: 0, outstandingPaise: 0 }).get(id);
  for (const l of nowOut) { const r = row(l.product?.productId); r.loansDisbursed += 1; r.netPaidPaise += l.disbursement.amountPaise ?? 0; }
  for (const p of nowPays) row(loanById.get(p.loanId).product?.productId).collectedPaise += p.amountPaise;
  for (const l of active) row(l.product?.productId).outstandingPaise += l.summary?.outstandingPaise ?? 0;

  return {
    asOf: now.toISOString(),
    range: { from: q.from, to: q.to, days },
    previousRange: { from: prevFrom, to: addDays(q.from, -1) },
    productId: q.productId ?? null,
    bucket: kind,
    out: { ...outOf(nowOut), previous: outOf(disbursedIn(prevStart, start)) },
    in: { ...inOf(nowPays, loanById), previous: inOf(paidIn(prevStart, start), loanById) },
    dues: { duePaise, paidPaise, efficiencyBps: duePaise ? Math.round((paidPaise * 10000) / duePaise) : null },
    book: {
      activeLoans: active.length, outstandingPaise, overdueLoans: overdue.length, overdueOutstandingPaise,
      parBps: outstandingPaise ? Math.round((overdueOutstandingPaise * 10000) / outstandingPaise) : 0,
      upcoming7Paise: sum(upcoming.filter((i) => i.dueDate <= in7), left), upcoming30Paise: sum(upcoming, left),
    },
    series: [...series.values()],
    byProduct: [...byProduct.values()].sort((a, b) => b.netPaidPaise - a.netPaidPaise || b.outstandingPaise - a.outstandingPaise),
  };
}

module.exports = { overview, buckets, keyFor };
