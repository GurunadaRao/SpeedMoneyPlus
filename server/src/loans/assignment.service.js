// Which agent collects on a loan (decision D-E). Two records, always written in the same transaction:
//   loans/{id}.assignedAgentId + assignmentId     the current agent (what every scope check reads)
//   agent_assignments/{asg_…}                     the history: { assignmentId, agentId, loanId, customerUid,
//       status: active | revoked | ended, assignedBy, assignedAt, endedAt, endedBy, endReason }
// One active assignment per loan: assigning another agent ends the previous one. A loan that closes ends its assignment
// (payments.service); if a reversal reopens the loan, the same assignment becomes active again.
const { z } = require('zod');
const { db } = require('../config/firebase');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { notifyAgent } = require('../lib/notify');
const { bump } = require('../lib/versioned');
const { dto } = require('../security/dto');
const { newId, ID, loanRef } = require('./common');

const AGENT_ID = /^[A-Za-z0-9_-]{6,128}$/;
const reason = z.string().trim().min(5).max(300);
const assignSchema = z.object({ agentId: z.string().regex(AGENT_ID).nullable(), reason: reason.optional() }).strict()
  .refine((b) => b.agentId !== null || b.reason, { message: 'a reason is required to remove the agent', path: ['reason'] });
const revokeSchema = z.object({ reason }).strict();
const listSchema = z.object({ status: z.enum(['active', 'revoked', 'ended']).optional() }).strict();

const assignmentRef = (id) => db().doc(`agent_assignments/${id}`);
const view = dto({ assignmentId: true, agentId: true, loanId: true, customerUid: true, status: true, assignedBy: true, assignedAt: true, endedAt: true, endedBy: true, endReason: true });

function end(tx, assignmentId, { status, by, why, now }) {
  tx.update(assignmentRef(assignmentId), { status, endedAt: now, endedBy: by, endReason: why });
}

// Staff assign an agent to an ACTIVE loan, move it to another agent, or remove it (agentId null, reason required).
async function assign(adminId, loanId, raw) {
  const b = assignSchema.parse(raw);
  return db().runTransaction(async (tx) => {
    const [loanSnap, agent] = await Promise.all([tx.get(loanRef(loanId)), b.agentId ? tx.get(db().doc(`agents/${b.agentId}`)) : null]);
    if (!loanSnap.exists || loanSnap.data().deletedAt) throw new AppError(404, 'NOT_FOUND');
    const loan = loanSnap.data();
    if (loan.status !== 'ACTIVE') throw new AppError(409, 'LOAN_NOT_ACTIVE');
    if (b.agentId && (!agent.exists || agent.data().status !== 'active')) throw new AppError(422, 'UNKNOWN_AGENT');
    const previous = loan.assignedAgentId ?? null;
    if (previous === b.agentId) return { loanId, agentId: previous, assignmentId: loan.assignmentId ?? null }; // idempotent

    const now = new Date();
    if (loan.assignmentId) end(tx, loan.assignmentId, { status: 'revoked', by: adminId, why: b.reason ?? 'Reassigned', now });
    let assignmentId = null;
    if (b.agentId) {
      assignmentId = newId('asg');
      tx.create(assignmentRef(assignmentId), {
        assignmentId, agentId: b.agentId, loanId, customerUid: loan.uid, status: 'active', assignedBy: adminId, assignedAt: now,
        endedAt: null, endedBy: null, endReason: null,
      });
      notifyAgent(tx, b.agentId, { type: 'loan_assigned', requestId: loanId, title: 'New customer assigned', body: 'A loan was added to your collections list.' });
    }
    if (previous) notifyAgent(tx, previous, { type: 'loan_unassigned', requestId: loanId, title: 'Customer removed', body: 'A loan was removed from your collections list.' });
    bump(tx, loanRef(loanId), loan, { assignedAgentId: b.agentId, assignmentId }, { now });
    audit(tx, { type: b.agentId ? 'agent_assigned' : 'agent_unassigned', uid: adminId, meta: { loanId, agentId: b.agentId, previousAgentId: previous, assignmentId, reason: b.reason ?? null } });
    return { loanId, agentId: b.agentId, assignmentId };
  });
}

async function revoke(adminId, agentId, assignmentId, raw) {
  const b = revokeSchema.parse(raw);
  return db().runTransaction(async (tx) => {
    const snap = await tx.get(assignmentRef(assignmentId));
    if (!snap.exists || snap.data().agentId !== agentId) throw new AppError(404, 'NOT_FOUND');
    const a = snap.data();
    if (a.status !== 'active') throw new AppError(409, 'ASSIGNMENT_NOT_ACTIVE');
    const loanSnap = await tx.get(loanRef(a.loanId));
    const now = new Date();
    end(tx, assignmentId, { status: 'revoked', by: adminId, why: b.reason, now });
    if (loanSnap.data().assignmentId === assignmentId) bump(tx, loanRef(a.loanId), loanSnap.data(), { assignedAgentId: null, assignmentId: null }, { now });
    notifyAgent(tx, agentId, { type: 'loan_unassigned', requestId: a.loanId, title: 'Customer removed', body: 'A loan was removed from your collections list.' });
    audit(tx, { type: 'agent_unassigned', uid: adminId, meta: { loanId: a.loanId, agentId: null, previousAgentId: agentId, assignmentId, reason: b.reason } });
    return view({ ...a, status: 'revoked', endedAt: now, endedBy: adminId, endReason: b.reason });
  });
}

async function listForAgent(agentId, query) {
  const q = listSchema.parse(query ?? {});
  let ref = db().collection('agent_assignments').where('agentId', '==', agentId);
  if (q.status) ref = ref.where('status', '==', q.status);
  const snap = await ref.orderBy('assignedAt', 'desc').limit(200).get();
  return { assignments: snap.docs.map((d) => view(d.data())) };
}

const assignmentIdParam = (v) => {
  if (typeof v !== 'string' || !ID('asg').test(v)) throw new AppError(404, 'NOT_FOUND');
  return v;
};

module.exports = { assign, revoke, listForAgent, assignmentRef, assignmentIdParam, view };
