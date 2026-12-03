// Admin views of field agents (Phase 3 M2.3): the list, one agent's overview, their collections and their customers.
// Read-only; staff see masked phones here (full numbers stay behind the audited PII endpoint).
const { z } = require('zod');
const { db } = require('../config/firebase');
const { dto } = require('../security/dto');
const { maskPhone } = require('../security/mask');
const staff = require('../admin/staff.service');
const { istDate } = require('./common');

const activeAssignments = (agentId) => db().collection('agent_assignments').where('agentId', '==', agentId).where('status', '==', 'active');
const countOf = async (q) => (await q.count().get()).data().count;
const istMidnight = (day) => new Date(`${day}T00:00:00+05:30`);

async function list() {
  // ponytail: one count query per agent; keep a counter on agents/{id} if the team grows past a few hundred.
  const snap = await db().collection('agents').orderBy('createdAt', 'desc').limit(500).get();
  const agents = snap.docs.map((d) => d.data());
  const counts = await Promise.all(agents.map((a) => countOf(activeAssignments(a.agentId))));
  return { agents: agents.map((a, i) => ({ ...staff.agentView(a), activeAssignments: counts[i] })) };
}

async function overview(rawId) {
  const agent = await staff.getAgentOr404(rawId);
  const id = agent.agentId;
  const [assigned, overdue, today, pending] = await Promise.all([
    countOf(activeAssignments(id)),
    countOf(db().collection('loans').where('assignedAgentId', '==', id).where('status', '==', 'ACTIVE').where('summary.overdue', '==', true)),
    db().collection('loan_payments').where('agentId', '==', id).where('createdAt', '>=', istMidnight(istDate())).get(),
    db().collection('cash_handovers').where('agentId', '==', id).where('status', '==', 'submitted').get(),
  ]);
  const todays = today.docs.map((d) => d.data()).filter((p) => p.status === 'completed');
  const sum = (channel) => todays.filter((p) => !channel || p.channel === channel).reduce((s, p) => s + p.amountPaise, 0);
  return {
    agent: staff.agentView(agent),
    activeAssignments: assigned,
    overdueLoans: overdue,
    today: { collections: todays.length, totalPaise: sum(), cashPaise: sum('cash'), onlinePaise: sum('online') },
    pendingHandoverPaise: pending.docs.reduce((s, d) => s + d.data().amountPaise, 0),
  };
}

const date = z.string().regex(/^\d{4}-\d{2}-\d{2}$/);
const collectionsQuery = z.object({ from: date.optional(), to: date.optional() }).strict();
const collectionView = dto({
  paymentId: true, loanId: true, amountPaise: true, channel: true, status: true, receiptNo: true, createdAt: true,
  carriedForward: { fromN: true, toN: true, amountPaise: true },
});

// Payments credited to the agent (cash they took, and online payments from orders they opened), newest first.
// `from` / `to` are India calendar dates, both inclusive.
async function collections(rawId, query) {
  const agent = await staff.getAgentOr404(rawId);
  const q = collectionsQuery.parse(query ?? {});
  let ref = db().collection('loan_payments').where('agentId', '==', agent.agentId);
  if (q.from) ref = ref.where('createdAt', '>=', istMidnight(q.from));
  if (q.to) ref = ref.where('createdAt', '<', new Date(istMidnight(q.to).getTime() + 864e5));
  const snap = await ref.orderBy('createdAt', 'desc').limit(500).get();
  const items = snap.docs.map((d) => d.data());
  const done = items.filter((p) => p.status === 'completed');
  return {
    totals: { count: done.length, totalPaise: done.reduce((s, p) => s + p.amountPaise, 0) },
    collections: items.map(collectionView),
  };
}

// The customers on the agent's active assignments, with where each loan stands.
async function customers(rawId) {
  const agent = await staff.getAgentOr404(rawId);
  const asg = (await activeAssignments(agent.agentId).limit(300).get()).docs.map((d) => d.data());
  if (!asg.length) return { customers: [] };
  const [loans, users] = await Promise.all([
    db().getAll(...asg.map((a) => db().doc(`loans/${a.loanId}`))),
    db().getAll(...asg.map((a) => db().doc(`users/${a.customerUid}`))),
  ]);
  return {
    customers: asg.map((a, i) => {
      const l = loans[i].data() || {};
      const u = users[i].data() || {};
      return {
        customerUid: a.customerUid, name: `${u.firstName || ''} ${u.lastName || ''}`.trim(), phoneMasked: u.phone ? maskPhone(u.phone) : null,
        loanId: a.loanId, assignmentId: a.assignmentId, assignedAt: a.assignedAt?.toDate?.().toISOString() ?? null,
        outstandingPaise: l.summary?.outstandingPaise ?? null, nextDueDate: l.summary?.nextDueDate ?? null, overdue: l.summary?.overdue ?? false,
      };
    }),
  };
}

module.exports = { list, overview, collections, customers };
