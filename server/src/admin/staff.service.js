// Staff and field-agent accounts, managed from the admin console (Phase 3 M2.1). There is no self sign-up for either.
//   admins  (staff.manage, super_admin only): create, change role, suspend/reactivate, set password
//   agents  (agents.manage):                  create, suspend/reactivate, set password
// The admin sets the first password and hands it over in person. A suspension or new password revokes every session
// at once (verifyAdminAuth / verifyAgentAuth also check the live status on each request). Nobody can change their own
// role or status, and the last active super_admin cannot be demoted or suspended.
const { z } = require('zod');
const { db, auth } = require('../config/firebase');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const hasher = require('../lib/passwordHasher');
const { email, phone } = require('../lib/validators');
const { maskPhone } = require('../security/mask');
const adminRepo = require('./admin.repository');
const agentRepo = require('../agent/agent.repository');

const STAFF_ID = /^[A-Za-z0-9_-]{6,128}$/;
const name = z.string().trim().min(2).max(80);
const password = z.string().min(1).max(hasher.MAX_LENGTH);
const reason = z.string().trim().min(5).max(500);
const adminCreate = z.object({ email, name, role: z.enum(adminRepo.ROLES), password }).strict();
const agentCreate = z.object({ email, name, phone, password }).strict();
const roleBody = z.object({ role: z.enum(adminRepo.ROLES) }).strict();
const statusBody = z.object({ status: z.enum(['active', 'suspended']), reason }).strict();
const passwordBody = z.object({ password }).strict();

const adminView = (a) => ({ adminId: a.adminId, email: a.email, name: a.name, role: a.role, status: a.status, lastLoginAt: a.lastLoginAt ?? null, createdAt: a.createdAt });
const agentView = (a) => ({
  agentId: a.agentId, email: a.email ?? null, name: a.name, phoneMasked: a.phone ? maskPhone(a.phone) : null, status: a.status,
  cashInHandPaise: a.cashInHandPaise || 0, lastLoginAt: a.lastLoginAt ?? null, createdAt: a.createdAt,
});

const staffId = (id) => {
  if (typeof id !== 'string' || !STAFF_ID.test(id)) throw new AppError(404, 'NOT_FOUND');
  return id;
};
const strongPassword = (pw, context) => {
  const violation = hasher.policyViolation(pw, context);
  if (violation) throw new AppError(422, 'WEAK_PASSWORD', undefined, { rule: violation });
};
// The Firebase user only exists after a first sign-in (custom token): nothing to revoke before that.
const revokeSessions = (uid) => auth().revokeRefreshTokens(uid).catch((e) => { if (e?.code !== 'auth/user-not-found') throw e; });

// ── admins ──
async function createAdmin(byUid, raw) {
  const b = adminCreate.parse(raw);
  strongPassword(b.password, [b.email.split('@')[0], ...b.name.split(/\s+/)]);
  const adminId = await adminRepo.create({ email: b.email, name: b.name, role: b.role, passwordRecord: await hasher.hash(b.password), createdBy: byUid });
  return adminView(await adminRepo.getAdmin(adminId));
}

async function listAdmins() {
  const snap = await db().collection('admins').orderBy('createdAt', 'desc').limit(500).get();
  return { admins: snap.docs.map((d) => adminView(d.data())) };
}

// Change one admin's role or status, guarding self-changes and the last super_admin. Returns the updated admin.
async function updateAdmin(byUid, rawId, patch, auditEvent) {
  const adminId = staffId(rawId);
  if (adminId === byUid) throw new AppError(409, 'CANNOT_CHANGE_SELF');
  const updated = await db().runTransaction(async (tx) => {
    const snap = await tx.get(adminRepo.adminRef(adminId));
    if (!snap.exists) throw new AppError(404, 'NOT_FOUND');
    const a = snap.data();
    const next = { ...a, ...patch };
    const losesSuper = a.role === 'super_admin' && a.status === 'active' && (next.role !== 'super_admin' || next.status !== 'active');
    if (losesSuper) {
      const supers = await tx.get(db().collection('admins').where('role', '==', 'super_admin').where('status', '==', 'active'));
      if (supers.size <= 1) throw new AppError(409, 'LAST_SUPER_ADMIN');
    }
    if (patch.role === a.role && patch.status === undefined) return a; // idempotent
    if (patch.status === a.status && patch.role === undefined) return a;
    tx.update(snap.ref, { ...patch, updatedAt: new Date() });
    audit(tx, { type: auditEvent.type, uid: byUid, meta: { adminId, ...auditEvent.meta(a) } });
    return next;
  });
  if (updated.status === 'suspended') await revokeSessions(adminId);
  return adminView(updated);
}

const setAdminRole = (byUid, id, raw) => {
  const { role } = roleBody.parse(raw);
  return updateAdmin(byUid, id, { role }, { type: 'admin_role_changed', meta: (a) => ({ from: a.role, to: role }) });
};

const setAdminStatus = (byUid, id, raw) => {
  const b = statusBody.parse(raw);
  return updateAdmin(byUid, id, { status: b.status }, { type: b.status === 'active' ? 'admin_reactivated' : 'admin_suspended', meta: () => ({ reason: b.reason }) });
};

async function setAdminPassword(byUid, rawId, raw) {
  const adminId = staffId(rawId);
  const b = passwordBody.parse(raw);
  const a = await adminRepo.getAdmin(adminId);
  if (!a) throw new AppError(404, 'NOT_FOUND');
  strongPassword(b.password, [a.email.split('@')[0], ...a.name.split(/\s+/)]);
  await adminRepo.setPassword(adminId, await hasher.hash(b.password), byUid);
  await revokeSessions(adminId);
  return { ok: true };
}

// ── agents ──
async function createAgent(byUid, raw) {
  const b = agentCreate.parse(raw);
  strongPassword(b.password, [b.email.split('@')[0], ...b.name.split(/\s+/)]);
  const agentId = await agentRepo.create({ email: b.email, name: b.name, phone: b.phone, passwordRecord: await hasher.hash(b.password), createdBy: byUid });
  return agentView(await agentRepo.getAgent(agentId));
}

async function getAgentOr404(rawId) {
  const a = await agentRepo.getAgent(staffId(rawId));
  if (!a) throw new AppError(404, 'NOT_FOUND');
  return a;
}

async function setAgentStatus(byUid, rawId, raw) {
  const agentId = staffId(rawId);
  const b = statusBody.parse(raw);
  const updated = await db().runTransaction(async (tx) => {
    const snap = await tx.get(agentRepo.agentRef(agentId));
    if (!snap.exists) throw new AppError(404, 'NOT_FOUND');
    const a = snap.data();
    if (a.status === b.status) return a; // idempotent
    tx.update(snap.ref, { status: b.status, updatedAt: new Date() });
    audit(tx, { type: b.status === 'active' ? 'agent_reactivated' : 'agent_suspended', uid: byUid, meta: { agentId, reason: b.reason } });
    return { ...a, status: b.status };
  });
  if (updated.status === 'suspended') await revokeSessions(agentId);
  return agentView(updated);
}

async function setAgentPassword(byUid, rawId, raw) {
  const a = await getAgentOr404(rawId);
  const b = passwordBody.parse(raw);
  strongPassword(b.password, [(a.email || '').split('@')[0], ...a.name.split(/\s+/)].filter(Boolean));
  await agentRepo.setPassword(a.agentId, await hasher.hash(b.password), byUid);
  await revokeSessions(a.agentId);
  return { ok: true };
}

module.exports = { createAdmin, listAdmins, setAdminRole, setAdminStatus, setAdminPassword, createAgent, setAgentStatus, setAgentPassword, getAgentOr404, agentView, staffId };
