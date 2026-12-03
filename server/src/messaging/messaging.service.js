// Outbound SMS / email / WhatsApp / voice messages (H3–H9): template → rules (consent, DND, quiet hours) → provider → tracked.
//   message_deliveries/{msg_…} = { msgId, uid, code, channel, language, category, status: queued|sent|delivered|read|failed|suppressed,
//     reason, retryable, attempts, providerId, to (masked), ref, vars, history[{status, at, reason}], createdAt, updatedAt, expireAt (TTL) }
// Transactional messages (receipts, payout, fees) always go out. Everything else needs the channel and the category switched
// on in the customer's preferences. Offers are also blocked by DND and outside 09:00–21:00 India time (promotional hours);
// texts, WhatsApp and calls also respect the customer's quiet hours. Email is never held back by the clock.
const crypto = require('node:crypto');
const { z } = require('zod');
const { db, FieldValue } = require('../config/firebase');
const config = require('../config');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { inDays } = require('../lib/ttl');
const { dto } = require('../security/dto');
const { maskPhone } = require('../security/mask');
const compliance = require('../compliance/compliance.service');
const templates = require('./templates');
const { getProvider, isConfigured } = require('./providers');

const MAX_ATTEMPTS = 3;
const PREF_CHANNEL = { sms: 'sms', email: 'email', whatsapp: 'whatsapp', ivr: 'sms' };
const col = () => db().collection('message_deliveries');
const sha = (s) => crypto.createHash('sha256').update(s).digest('hex');

const toMin = (hhmm) => { const [h, m] = hhmm.split(':').map(Number); return h * 60 + m; };
const istMinutes = (now) => { const d = new Date(now.getTime() + 19800e3); return d.getUTCHours() * 60 + d.getUTCMinutes(); };
// True when the India clock is inside [start, end); the window may wrap midnight.
function inWindow(now, start, end) {
  const n = istMinutes(now); const s = toMin(start); const e = toMin(end);
  return s <= e ? n >= s && n < e : n >= s || n < e;
}

// Pure: why this message must not be sent now, or null.
function suppression({ category, channel, prefs, dnd, hasContact, now }) {
  if (!hasContact) return 'NO_CONTACT';
  if (category === 'transactional') return null;
  if (!prefs.channels[PREF_CHANNEL[channel]]) return 'CHANNEL_OFF';
  if (!prefs.categories[category]) return 'CATEGORY_OFF';
  if (category === 'offers' && dnd) return 'DND';
  if (channel === 'email') return null;
  if (category === 'offers' && inWindow(now, '21:00', '09:00')) return 'OUTSIDE_PROMO_HOURS';
  if (prefs.quietHours.enabled && inWindow(now, prefs.quietHours.start, prefs.quietHours.end)) return 'QUIET_HOURS';
  return null;
}

const view = dto({
  msgId: true, uid: true, code: true, channel: true, language: true, category: true, status: true, reason: true, attempts: true, providerId: true, to: true, ref: true,
  history: [{ status: true, at: true, reason: true }], createdAt: true, updatedAt: true,
});

async function dispatch(ref, m, to, rendered) {
  const now = new Date();
  try {
    const { providerId } = await getProvider(m.channel).send({ to, subject: rendered.subject, body: rendered.body, language: rendered.language, msgId: m.msgId });
    await ref.update({ status: 'sent', retryable: false, providerId, attempts: m.attempts + 1, updatedAt: now, history: FieldValue.arrayUnion({ status: 'sent', at: now }) });
    return 'sent';
  } catch (e) {
    const reason = String(e.code ?? 'SEND_FAILED').slice(0, 60);
    const attempts = m.attempts + 1;
    await ref.update({ status: 'failed', reason, retryable: e.transient === true && attempts < MAX_ATTEMPTS, attempts, updatedAt: now, history: FieldValue.arrayUnion({ status: 'failed', at: now, reason }) });
    return 'failed';
  }
}

// Sends template `code` to customer `uid` on each wanted channel. `ref` makes it idempotent: the same (customer, template,
// channel, ref) is recorded once, so a job that runs twice never messages twice. Returns one result per channel.
async function send(uid, code, vars = {}, { channels, ref = null, now = new Date() } = {}) {
  const tpl = await templates.get(code);
  const [userSnap, prefs, prefDoc] = await Promise.all([db().doc(`users/${uid}`).get(), compliance.getPrefs(uid), db().doc(`user_prefs/${uid}`).get()]);
  if (!userSnap.exists) throw new AppError(404, 'NOT_FOUND');
  const user = userSnap.data();
  const dnd = prefDoc.data()?.dnd === true;
  const out = [];
  for (const channel of (channels ?? templates.CHANNELS).filter((c) => tpl.channels[c])) {
    const rendered = templates.render(tpl, channel, prefs.language, vars); // a bad call fails here, before anything is written
    const to = channel === 'email' ? user.email : user.phone;
    // A channel with no vendor connected is off: recorded as suppressed, never attempted (and never retried as failed).
    const reason = !isConfigured(channel) ? 'CHANNEL_NOT_CONFIGURED' : suppression({ category: tpl.category, channel, prefs, dnd, hasContact: !!to, now });
    const msgId = ref ? `msg_${sha(`${uid}|${code}|${channel}|${ref}`).slice(0, 24)}` : `msg_${crypto.randomBytes(12).toString('hex')}`;
    const doc = {
      msgId, uid, code, channel, language: rendered.language, category: tpl.category, status: reason ? 'suppressed' : 'queued', ...(reason ? { reason } : {}),
      attempts: 0, retryable: false, ref, vars, to: to ? (channel === 'email' ? to.replace(/^(.).*(@.*)$/, '$1***$2') : maskPhone(to)) : null,
      history: [{ status: reason ? 'suppressed' : 'queued', at: now, ...(reason ? { reason } : {}) }], createdAt: now, updatedAt: now, expireAt: inDays(config.policy.notificationRetentionDays, now),
    };
    try {
      await col().doc(msgId).create(doc);
    } catch (e) {
      if (e.code !== 6) throw e; // 6 = ALREADY_EXISTS: the same message was recorded before
      const prev = (await col().doc(msgId).get()).data();
      out.push({ channel, msgId, status: prev.status, duplicate: true });
      continue;
    }
    out.push({ channel, msgId, status: reason ? 'suppressed' : await dispatch(col().doc(msgId), doc, to, rendered), ...(reason ? { reason } : {}) });
  }
  return out;
}

// For event hooks: a messaging problem must never fail the business operation that triggered it.
async function sendQuiet(uid, code, vars, opts) {
  try { return await send(uid, code, vars, opts); } catch (e) { console.error(`[messaging] ${code} to ${uid} not sent: ${e.code ?? e.message}`); return []; }
}

// Provider says what happened to a message (a webhook, or a poll). Status only moves forward; a late "failed" never undoes "delivered".
const RANK = { queued: 0, sent: 1, delivered: 2, read: 3 };
const receiptSchema = z.object({ providerId: z.string().min(4).max(100), status: z.enum(['delivered', 'read', 'failed']), reason: z.string().max(60).optional() }).strict();
const receiptsSchema = z.object({ events: z.array(z.unknown()).min(1).max(200) }).strict();

async function applyReceipts(raw) {
  const { events } = receiptsSchema.parse(raw);
  let applied = 0; let ignored = 0;
  for (const e of events) {
    const parsed = receiptSchema.safeParse(e);
    if (!parsed.success) { ignored += 1; continue; }
    const { providerId, status, reason } = parsed.data;
    const hit = (await col().where('providerId', '==', providerId).limit(1).get()).docs[0];
    if (!hit) { ignored += 1; continue; }
    const changed = await db().runTransaction(async (tx) => {
      const m = (await tx.get(hit.ref)).data();
      const ok = status === 'failed' ? m.status === 'sent' : RANK[status] > (RANK[m.status] ?? 99);
      if (!ok) return false;
      const now = new Date();
      tx.update(hit.ref, { status, ...(reason ? { reason } : {}), updatedAt: now, history: FieldValue.arrayUnion({ status, at: now, ...(reason ? { reason } : {}) }) });
      return true;
    });
    if (changed) applied += 1; else ignored += 1;
  }
  return { applied, ignored };
}

// Job: transient failures are tried again (at most MAX_ATTEMPTS in all), no sooner than 15 minutes apart.
async function retryFailed(now = new Date()) {
  const snap = await col().where('status', '==', 'failed').where('retryable', '==', true).limit(200).get();
  let n = 0;
  for (const d of snap.docs) {
    const m = d.data();
    if (now.getTime() - m.updatedAt.toDate().getTime() < 15 * 60e3) continue;
    try {
      const [tpl, user] = await Promise.all([templates.get(m.code), db().doc(`users/${m.uid}`).get()]);
      const to = m.channel === 'email' ? user.data()?.email : user.data()?.phone;
      if (!to) { await d.ref.update({ retryable: false, reason: 'NO_CONTACT', updatedAt: now }); continue; }
      await dispatch(d.ref, m, to, templates.render(tpl, m.channel, m.language, m.vars));
      n += 1;
    } catch (e) {
      await d.ref.update({ retryable: false, reason: String(e.code ?? 'RETRY_FAILED').slice(0, 60), updatedAt: now });
    }
  }
  return n;
}

const listSchema = z.object({
  uid: z.string().regex(/^[A-Za-z0-9_-]{6,128}$/).optional(), code: z.string().regex(/^[a-z][a-z0-9_]{2,40}$/).optional(),
  status: z.enum(['queued', 'sent', 'delivered', 'read', 'failed', 'suppressed']).optional(), channel: z.enum(templates.CHANNELS).optional(),
}).strict();

// One filter goes to Firestore (uid, code or status — each has an index with createdAt); the rest are applied to the page.
async function listDeliveries(query) {
  const q = listSchema.parse(query ?? {});
  const first = ['uid', 'code', 'status'].find((k) => q[k]);
  let ref = col();
  if (first) ref = ref.where(first, '==', q[first]);
  const docs = (await ref.orderBy('createdAt', 'desc').limit(200).get()).docs.map((d) => d.data());
  return { deliveries: docs.filter((m) => ['uid', 'code', 'status', 'channel'].every((k) => !q[k] || m[k] === q[k])).map(view) };
}

async function stats(days = 7) {
  const since = new Date(Date.now() - Math.min(Math.max(Number(days) || 7, 1), 90) * 864e5);
  const docs = (await col().where('createdAt', '>=', since).limit(5000).get()).docs.map((d) => d.data()); // ponytail: first 5,000 of the window; pre-aggregate if volume grows
  const byChannel = {};
  for (const m of docs) {
    const c = (byChannel[m.channel] ??= { total: 0 });
    c.total += 1;
    c[m.status] = (c[m.status] || 0) + 1;
  }
  return { since: since.toISOString(), total: docs.length, byChannel };
}

const manualSchema = z.object({
  uid: z.string().regex(/^[A-Za-z0-9_-]{6,128}$/), code: z.string().regex(/^[a-z][a-z0-9_]{2,40}$/),
  vars: z.record(z.string(), z.union([z.string(), z.number()])).default({}), channels: z.array(z.enum(templates.CHANNELS)).min(1).optional(),
}).strict();

async function sendManual(adminId, raw) {
  const b = manualSchema.parse(raw);
  const results = await send(b.uid, b.code, b.vars, { channels: b.channels });
  await db().runTransaction(async (tx) => { audit(tx, { type: 'message_sent_manual', uid: adminId, meta: { to: b.uid, code: b.code, results: results.map((r) => `${r.channel}:${r.status}`) } }); });
  return { results };
}

// Customer's do-not-disturb choice: blocks promotional messages. It never blocks receipts, payout or fee notices.
async function getDnd(uid) {
  return { enabled: (await db().doc(`user_prefs/${uid}`).get()).data()?.dnd === true };
}

async function setDnd(uid, raw) {
  const b = z.object({ enabled: z.boolean() }).strict().parse(raw);
  await db().runTransaction(async (tx) => {
    tx.set(db().doc(`user_prefs/${uid}`), { dnd: b.enabled, updatedAt: new Date() }, { merge: true });
    audit(tx, { type: 'dnd_set', uid, meta: { enabled: b.enabled } });
  });
  return { enabled: b.enabled };
}

module.exports = { inWindow, suppression, send, sendQuiet, applyReceipts, retryFailed, listDeliveries, stats, sendManual, getDnd, setDnd, MAX_ATTEMPTS };
