// A personal in-app inbox ({owner}/notifications): customers (users/{uid}) and agents (agents/{id}). The shared admin
// inbox lives in loans/overview.service.js. Notification texts are PII-free; requestId points at the loan or request.
const { z } = require('zod');
const { db } = require('../config/firebase');
const { AppError } = require('../errors');
const { dto } = require('../security/dto');

const view = dto({ id: true, type: true, requestId: true, title: true, body: true, read: true, createdAt: true });
const readSchema = z.object({ ids: z.array(z.string().regex(/^[A-Za-z0-9]{10,40}$/)).min(1).max(50).optional(), all: z.literal(true).optional() }).strict()
  .refine((v) => Boolean(v.ids) !== Boolean(v.all), { message: 'give ids or all' });

async function list(ownerPath) {
  const col = db().collection(`${ownerPath}/notifications`);
  const [snap, unread] = await Promise.all([
    col.orderBy('createdAt', 'desc').limit(50).get(),
    col.where('read', '==', false).count().get(),
  ]);
  return { unread: unread.data().count, notifications: snap.docs.map((d) => view({ id: d.id, ...d.data(), read: d.data().read === true })) };
}

async function markRead(ownerPath, raw) {
  const b = readSchema.parse(raw);
  const col = db().collection(`${ownerPath}/notifications`);
  const batch = db().batch();
  if (b.all) (await col.where('read', '==', false).limit(400).get()).docs.forEach((d) => batch.update(d.ref, { read: true }));
  else b.ids.forEach((id) => batch.update(col.doc(id), { read: true })); // only inside this owner's inbox
  try { await batch.commit(); } catch (e) { if (e.code === 5) throw new AppError(404, 'NOT_FOUND'); throw e; } // 5 = NOT_FOUND
  return { ok: true };
}

module.exports = { list, markRead };
