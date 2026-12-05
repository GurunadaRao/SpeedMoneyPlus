// Phase 4 M15–M18: grievances (E9/F10/D7), consent (D11), data-subject requests (D12), communication preferences (H4/E15/E16).
//   grievances/{grv_…}            = { grvId, uid, loanId|null, category, subject, description, status: open|in_progress|escalated|resolved|closed,
//                                     assignedTo|null, slaDueAt, resolution, resolvedAt, rating, createdAt }
//   grievances/{id}/messages/{…}  = { by: customer|staff, byId, text, internal, at }          (internal notes never reach the customer)
//   consents/{uid}                = { purposes: { <purpose>: { granted, version, at } } }      consents/{uid}/events/{…} = append-only history
//   data_requests/{dsr_…}         = { dsrId, uid, type: access|correction|erasure, details, status: pending|completed|rejected, dueAt, … }
//   user_prefs/{uid}              = { language, channels{}, categories{}, quietHours }
const crypto = require('node:crypto');
const { z } = require('zod');
const { db } = require('../config/firebase');
const config = require('../config');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { notifyAdmins, notifyCustomer } = require('../lib/notify');
const { dto } = require('../security/dto');
const { customerLoan } = require('../loans/dto');
const { newId, ID } = require('../loans/common');
const adminUsers = require('../admin/adminUsers.service');

const DAY = 864e5;
const iso = (v) => (v?.toDate ? v.toDate().toISOString() : v instanceof Date ? v.toISOString() : null);
const grvRef = (id) => db().doc(`grievances/${id}`);
const grvId = (v) => {
  if (typeof v !== 'string' || !ID('grv').test(v)) throw new AppError(404, 'NOT_FOUND');
  return v;
};

// ── grievances ──
const CATEGORIES = ['payment', 'loan_terms', 'agent_conduct', 'privacy', 'disbursement', 'other'];
const fileSchema = z.object({
  category: z.enum(CATEGORIES), loanId: z.string().regex(ID('ln')).optional(),
  subject: z.string().trim().min(5).max(120), description: z.string().trim().min(10).max(2000),
}).strict();
const textSchema = z.object({ text: z.string().trim().min(1).max(2000) }).strict();

const customerGrievance = dto({ grvId: true, category: true, loanId: true, subject: true, description: true, status: true, slaDueAt: true, resolution: true, resolvedAt: true, rating: true, createdAt: true });
const staffGrievance = dto({
  grvId: true, uid: true, category: true, loanId: true, subject: true, description: true, status: true, assignedTo: true, slaDueAt: true,
  resolution: true, resolvedAt: true, resolvedBy: true, rating: true, escalatedAt: true, createdAt: true,
});
const messageView = (m, staff) => ({ by: m.by, ...(staff ? { byId: m.byId, internal: m.internal === true } : {}), text: m.text, at: iso(m.at) });

async function messagesOf(id, staff) {
  const snap = await grvRef(id).collection('messages').orderBy('at', 'asc').limit(200).get();
  return snap.docs.map((d) => d.data()).filter((m) => staff || !m.internal).map((m) => messageView(m, staff));
}

async function fileGrievance(uid, raw, idemKey = null) {
  const b = fileSchema.parse(raw);
  const id = idemKey ? `grv_${crypto.createHash('sha256').update(`${uid}\n${idemKey}`).digest('hex').slice(0, 24)}` : newId('grv');
  const open = (await db().collection('grievances').where('uid', '==', uid).where('status', 'in', ['open', 'in_progress', 'escalated']).count().get()).data().count;
  return db().runTransaction(async (tx) => {
    const [existing, loan] = await Promise.all([tx.get(grvRef(id)), b.loanId ? tx.get(db().doc(`loans/${b.loanId}`)) : null]);
    if (existing.exists) return customerGrievance(existing.data()); // same Idempotency-Key: same grievance
    if (open >= config.policy.maxOpenGrievances) throw new AppError(409, 'TOO_MANY_OPEN_GRIEVANCES');
    if (b.loanId && (!loan.exists || loan.data().uid !== uid)) throw new AppError(404, 'NOT_FOUND');
    const now = new Date();
    const doc = { grvId: id, uid, loanId: b.loanId ?? null, category: b.category, subject: b.subject, description: b.description, status: 'open', assignedTo: null, slaDueAt: new Date(now.getTime() + config.policy.grievanceSlaDays * DAY), createdAt: now };
    tx.create(grvRef(id), doc);
    notifyAdmins(tx, { type: 'grievance_filed', requestId: id, title: 'New grievance', body: 'A customer filed a grievance.' });
    audit(tx, { type: 'grievance_filed', uid, meta: { grvId: id, category: b.category } });
    return customerGrievance(doc);
  });
}

const listOwnGrievances = async (uid) => ({ grievances: (await db().collection('grievances').where('uid', '==', uid).orderBy('createdAt', 'desc').limit(50).get()).docs.map((d) => customerGrievance(d.data())) });

async function ownGrievance(uid, rawId) {
  const id = grvId(rawId);
  const g = (await grvRef(id).get()).data();
  if (!g || g.uid !== uid) throw new AppError(404, 'NOT_FOUND');
  return { grievance: customerGrievance(g), messages: await messagesOf(id, false) };
}

async function customerReply(uid, rawId, raw) {
  const id = grvId(rawId);
  const b = textSchema.parse(raw);
  await db().runTransaction(async (tx) => {
    const g = (await tx.get(grvRef(id))).data();
    if (!g || g.uid !== uid) throw new AppError(404, 'NOT_FOUND');
    if (g.status === 'closed' || (g.status === 'resolved' && Date.now() - g.resolvedAt.toMillis() > 7 * DAY)) throw new AppError(409, 'GRIEVANCE_CLOSED');
    const now = new Date();
    tx.create(grvRef(id).collection('messages').doc(), { by: 'customer', byId: uid, text: b.text, internal: false, at: now });
    if (g.status === 'resolved') tx.update(grvRef(id), { status: 'in_progress', reopenedAt: now }); // a reply within a week reopens it
    notifyAdmins(tx, { type: 'grievance_reply', requestId: id, title: 'Grievance reply', body: 'A customer replied to a grievance.' });
  });
  return { ok: true };
}

const rateSchema = z.object({ rating: z.number().int().min(1).max(5) }).strict();
async function rate(uid, rawId, raw) {
  const id = grvId(rawId);
  const b = rateSchema.parse(raw);
  await db().runTransaction(async (tx) => {
    const g = (await tx.get(grvRef(id))).data();
    if (!g || g.uid !== uid) throw new AppError(404, 'NOT_FOUND');
    if (g.status !== 'resolved' && g.status !== 'closed') throw new AppError(409, 'NOT_RESOLVED');
    tx.update(grvRef(id), { rating: b.rating });
  });
  return { ok: true };
}

const adminQuery = z.object({ status: z.enum(['open', 'in_progress', 'escalated', 'resolved', 'closed']).optional(), assignedTo: z.string().regex(/^[A-Za-z0-9_-]{6,128}$/).optional() }).strict();
async function listGrievances(query) {
  const q = adminQuery.parse(query ?? {});
  let ref = db().collection('grievances');
  if (q.status) ref = ref.where('status', '==', q.status);
  if (q.assignedTo) ref = ref.where('assignedTo', '==', q.assignedTo);
  return { grievances: (await ref.orderBy('createdAt', 'desc').limit(100).get()).docs.map((d) => staffGrievance(d.data())) };
}

async function staffGrievanceDetail(rawId) {
  const id = grvId(rawId);
  const g = (await grvRef(id).get()).data();
  if (!g) throw new AppError(404, 'NOT_FOUND');
  return { grievance: staffGrievance(g), messages: await messagesOf(id, true) };
}

const staffAction = (fn) => async (adminId, rawId, raw) => {
  const id = grvId(rawId);
  return db().runTransaction(async (tx) => {
    const snap = await tx.get(grvRef(id));
    if (!snap.exists) throw new AppError(404, 'NOT_FOUND');
    const g = snap.data();
    if (g.status === 'closed') throw new AppError(409, 'GRIEVANCE_CLOSED');
    return fn(tx, g, adminId, raw, new Date());
  });
};

const assignSchema = z.object({ assignee: z.string().regex(/^[A-Za-z0-9_-]{6,128}$/) }).strict();
const assign = staffAction((tx, g, adminId, raw, now) => {
  const b = assignSchema.parse(raw);
  tx.update(grvRef(g.grvId), { assignedTo: b.assignee, status: g.status === 'open' ? 'in_progress' : g.status, assignedAt: now });
  audit(tx, { type: 'grievance_assigned', uid: adminId, meta: { grvId: g.grvId, assignee: b.assignee } });
  return { grvId: g.grvId, assignedTo: b.assignee };
});

const staffReplySchema = z.object({ text: z.string().trim().min(1).max(2000), internal: z.boolean().default(false) }).strict();
const staffReply = staffAction((tx, g, adminId, raw, now) => {
  const b = staffReplySchema.parse(raw);
  tx.create(grvRef(g.grvId).collection('messages').doc(), { by: 'staff', byId: adminId, text: b.text, internal: b.internal, at: now });
  if (g.status === 'open') tx.update(grvRef(g.grvId), { status: 'in_progress', assignedTo: g.assignedTo ?? adminId });
  if (!b.internal) notifyCustomer(tx, g.uid, { type: 'grievance_update', requestId: g.grvId, title: 'Update on your grievance', body: 'We replied to your grievance. Open it to read.' });
  return { ok: true };
});

const resolveSchema = z.object({ resolution: z.string().trim().min(10).max(1000) }).strict();
const resolve = staffAction((tx, g, adminId, raw, now) => {
  const b = resolveSchema.parse(raw);
  if (g.status === 'resolved') throw new AppError(409, 'ALREADY_RESOLVED');
  tx.update(grvRef(g.grvId), { status: 'resolved', resolution: b.resolution, resolvedAt: now, resolvedBy: adminId });
  notifyCustomer(tx, g.uid, { type: 'grievance_update', requestId: g.grvId, title: 'Your grievance is resolved', body: 'Your grievance has been resolved. Open it to read the resolution.' });
  audit(tx, { type: 'grievance_resolved', uid: adminId, meta: { grvId: g.grvId } });
  return { grvId: g.grvId, status: 'resolved' };
});

const closeGrievance = staffAction((tx, g, adminId) => {
  if (g.status !== 'resolved') throw new AppError(409, 'NOT_RESOLVED');
  tx.update(grvRef(g.grvId), { status: 'closed', closedAt: new Date() });
  audit(tx, { type: 'grievance_closed', uid: adminId, meta: { grvId: g.grvId } });
  return { grvId: g.grvId, status: 'closed' };
});

// Hourly: grievances past their resolution deadline are escalated once and the admins are alerted.
async function grievanceSlaScan(now = new Date()) {
  const snap = await db().collection('grievances').where('status', 'in', ['open', 'in_progress']).where('slaDueAt', '<', now).limit(200).get();
  let n = 0;
  for (const d of snap.docs) {
    n += await db().runTransaction(async (tx) => {
      const g = (await tx.get(d.ref)).data();
      if (!['open', 'in_progress'].includes(g.status) || g.slaDueAt.toMillis() >= now.getTime()) return 0;
      tx.update(d.ref, { status: 'escalated', escalatedAt: now });
      notifyAdmins(tx, { type: 'grievance_sla_breached', requestId: g.grvId, title: 'Grievance overdue', body: 'A grievance passed its resolution deadline.' });
      audit(tx, { type: 'grievance_escalated', uid: 'sla-job', meta: { grvId: g.grvId } });
      return 1;
    });
  }
  return n;
}

// ── consent ──
// Purposes a customer may choose to allow. Things the service cannot run without (KYC, servicing the loan) rest on
// a different lawful basis and are not listed here.
const CATALOG = {
  marketing_comms: { version: 1, title: 'Offers and promotions', description: 'Send me offers about new loans and features by SMS, email and notifications.' },
  credit_bureau: { version: 1, title: 'Credit bureau reporting', description: 'Share my loan repayment history with credit information companies.' },
  partner_sharing: { version: 1, title: 'Partner sharing', description: 'Share my contact details with partners who offer related financial products.' },
  analytics: { version: 1, title: 'App analytics', description: 'Help improve the app by collecting anonymous usage data.' },
};
const consentRef = (uid) => db().doc(`consents/${uid}`);

async function listConsents(uid) {
  const cur = (await consentRef(uid).get()).data()?.purposes ?? {};
  return { consents: Object.entries(CATALOG).map(([purpose, c]) => ({ purpose, ...c, granted: cur[purpose]?.granted === true, decidedAt: iso(cur[purpose]?.at), decidedVersion: cur[purpose]?.version ?? null })) };
}

const consentSchema = z.object({ granted: z.boolean() }).strict();
async function setConsent(uid, purpose, raw, ctx = {}) {
  if (!Object.hasOwn(CATALOG, purpose)) throw new AppError(404, 'NOT_FOUND');
  const b = consentSchema.parse(raw);
  await db().runTransaction(async (tx) => {
    const now = new Date();
    tx.set(consentRef(uid), { uid, purposes: { [purpose]: { granted: b.granted, version: CATALOG[purpose].version, at: now } } }, { merge: true });
    tx.create(consentRef(uid).collection('events').doc(), { purpose, granted: b.granted, version: CATALOG[purpose].version, at: now, ip: ctx.ip ?? null, userAgent: String(ctx.userAgent ?? '').slice(0, 200) });
    audit(tx, { type: b.granted ? 'consent_granted' : 'consent_withdrawn', uid, meta: { purpose } });
  });
  return { purpose, granted: b.granted };
}
const isGranted = async (uid, purpose) => (await consentRef(uid).get()).data()?.purposes?.[purpose]?.granted === true;

// ── data-subject requests ──
const dsrSchema = z.object({ type: z.enum(['access', 'correction', 'erasure']), details: z.string().trim().min(5).max(1000).optional() }).strict();
const dsrView = dto({ dsrId: true, type: true, details: true, status: true, dueAt: true, decisionNote: true, decidedAt: true, createdAt: true });

async function requestData(uid, raw) {
  const b = dsrSchema.parse(raw);
  const dup = await db().collection('data_requests').where('uid', '==', uid).where('type', '==', b.type).where('status', '==', 'pending').limit(1).get();
  if (!dup.empty) throw new AppError(409, 'REQUEST_ALREADY_PENDING');
  const now = new Date();
  const doc = { dsrId: newId('dsr'), uid, type: b.type, details: b.details ?? null, status: 'pending', dueAt: new Date(now.getTime() + config.policy.dsrDueDays * DAY), createdAt: now };
  await db().runTransaction(async (tx) => {
    tx.create(db().doc(`data_requests/${doc.dsrId}`), doc);
    notifyAdmins(tx, { type: 'data_request', requestId: doc.dsrId, title: 'Data request', body: 'A customer made a data request.' });
    audit(tx, { type: 'data_request_made', uid, meta: { dsrId: doc.dsrId, type: b.type } });
  });
  return dsrView(doc);
}

const listOwnRequests = async (uid) => ({ requests: (await db().collection('data_requests').where('uid', '==', uid).orderBy('createdAt', 'desc').limit(50).get()).docs.map((d) => dsrView(d.data())) });

// Everything we hold about the customer that they may take with them. Identifiers inside loans stay masked (the same view the app shows).
async function exportMine(uid) {
  const [user, loans, grievances, consents, prefs] = await Promise.all([
    db().doc(`users/${uid}`).get(),
    db().collection('loans').where('uid', '==', uid).orderBy('createdAt', 'desc').limit(100).get(),
    db().collection('grievances').where('uid', '==', uid).orderBy('createdAt', 'desc').limit(100).get(),
    listConsents(uid),
    getPrefs(uid),
  ]);
  const u = user.data();
  if (!u) throw new AppError(404, 'NOT_FOUND');
  const loanDocs = loans.docs.map((d) => d.data());
  const pays = await Promise.all(loanDocs.map((l) => db().collection('loan_payments').where('loanId', '==', l.loanId).orderBy('createdAt', 'desc').limit(200).get()));
  const out = {
    exportedAt: new Date().toISOString(),
    profile: dto({ firstName: true, lastName: true, dob: true, gender: true, email: true, phone: true, address: { line1: true, line2: true, city: true, state: true, pincode: true, country: true }, accountStatus: true, createdAt: true })(u),
    loans: loanDocs.map(customerLoan),
    payments: pays.flatMap((s) => s.docs.map((d) => dto({ paymentId: true, loanId: true, amountPaise: true, channel: true, status: true, receiptNo: true, createdAt: true })(d.data()))),
    grievances: grievances.docs.map((d) => customerGrievance(d.data())),
    consents: consents.consents, preferences: prefs,
  };
  const now = new Date();
  const dsrId = newId('dsr');
  await db().doc(`data_requests/${dsrId}`).create({ dsrId, uid, type: 'access', details: 'self-service export', status: 'completed', dueAt: now, decidedAt: now, createdAt: now });
  await db().collection('audit_events').add({ type: 'data_exported', uid, meta: { dsrId }, at: now });
  return out;
}

const dsrQuery = z.object({ status: z.enum(['pending', 'completed', 'rejected']).optional(), type: z.enum(['access', 'correction', 'erasure']).optional() }).strict();
async function listDataRequests(query) {
  const q = dsrQuery.parse(query ?? {});
  let ref = db().collection('data_requests');
  if (q.status) ref = ref.where('status', '==', q.status);
  if (q.type) ref = ref.where('type', '==', q.type);
  return { requests: (await ref.orderBy('createdAt', 'desc').limit(100).get()).docs.map((d) => ({ ...dsrView(d.data()), uid: d.data().uid })) };
}

const decideSchema = z.object({ approve: z.boolean(), note: z.string().trim().min(5).max(300) }).strict();
// Approving an erasure request archives the account (guarded: no open loan): sign-in removed, records kept as lending
// law requires (admin/adminUsers.service.js). If that refuses, the request stays pending.
async function decideDataRequest(adminId, rawId, raw) {
  if (typeof rawId !== 'string' || !ID('dsr').test(rawId)) throw new AppError(404, 'NOT_FOUND');
  const b = decideSchema.parse(raw);
  const ref = db().doc(`data_requests/${rawId}`);
  const r = (await ref.get()).data();
  if (!r) throw new AppError(404, 'NOT_FOUND');
  if (r.status !== 'pending') throw new AppError(409, 'ALREADY_DECIDED');
  if (b.approve && r.type === 'erasure') await adminUsers.archive(adminId, r.uid, { reason: b.note, confirm: 'ARCHIVE' });
  const now = new Date();
  await db().runTransaction(async (tx) => {
    tx.update(ref, { status: b.approve ? 'completed' : 'rejected', decidedBy: adminId, decidedAt: now, decisionNote: b.note });
    if (r.type !== 'erasure' || !b.approve) notifyCustomer(tx, r.uid, { type: 'data_request_update', requestId: r.dsrId, title: 'Update on your data request', body: 'Your data request has been reviewed. Open the app for the outcome.' });
    audit(tx, { type: b.approve ? 'data_request_completed' : 'data_request_rejected', uid: adminId, meta: { dsrId: r.dsrId, type: r.type } });
  });
  return { dsrId: r.dsrId, status: b.approve ? 'completed' : 'rejected' };
}

// ── preferences ──
const LANGUAGES = ['en', 'hi', 'bn', 'ta', 'te', 'mr', 'gu', 'kn', 'ml', 'pa'];
const PREF_DEFAULTS = {
  language: 'en', channels: { push: true, sms: true, email: true, whatsapp: false },
  categories: { payment_reminders: true, loan_updates: true, offers: false }, quietHours: { enabled: false, start: '21:00', end: '08:00' },
};
const HHMM = /^([01]\d|2[0-3]):[0-5]\d$/;
const prefsSchema = z.object({
  language: z.enum(LANGUAGES),
  channels: z.object({ push: z.boolean(), sms: z.boolean(), email: z.boolean(), whatsapp: z.boolean() }).partial().strict(),
  categories: z.object({ payment_reminders: z.boolean(), loan_updates: z.boolean(), offers: z.boolean() }).partial().strict(),
  quietHours: z.object({ enabled: z.boolean(), start: z.string().regex(HHMM), end: z.string().regex(HHMM) }).partial().strict(),
}).partial().strict();

async function getPrefs(uid) {
  const p = (await db().doc(`user_prefs/${uid}`).get()).data() ?? {};
  return { language: p.language ?? PREF_DEFAULTS.language, channels: { ...PREF_DEFAULTS.channels, ...p.channels }, categories: { ...PREF_DEFAULTS.categories, ...p.categories }, quietHours: { ...PREF_DEFAULTS.quietHours, ...p.quietHours } };
}

// Offers need marketing consent as well as the switch: turning "offers" on records that consent.
async function setPrefs(uid, raw, ctx = {}) {
  const b = prefsSchema.parse(raw);
  const cur = (await db().doc(`user_prefs/${uid}`).get()).data() ?? {};
  const next = {
    ...(b.language ? { language: b.language } : {}),
    channels: { ...cur.channels, ...b.channels }, categories: { ...cur.categories, ...b.categories }, quietHours: { ...cur.quietHours, ...b.quietHours }, updatedAt: new Date(),
  };
  await db().doc(`user_prefs/${uid}`).set(next, { merge: true });
  if (b.categories?.offers !== undefined) await setConsent(uid, 'marketing_comms', { granted: b.categories.offers }, ctx);
  return getPrefs(uid);
}

module.exports = {
  CATEGORIES, CATALOG, LANGUAGES, fileGrievance, listOwnGrievances, ownGrievance, customerReply, rate, listGrievances, staffGrievanceDetail, assign, staffReply, resolve,
  closeGrievance, grievanceSlaScan, listConsents, setConsent, isGranted, requestData, listOwnRequests, exportMine, listDataRequests, decideDataRequest, getPrefs, setPrefs,
};
