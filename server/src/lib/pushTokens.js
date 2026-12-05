// FCM device tokens (Phase 3 M9). One document per device under the owner, keyed by a hash of the token:
//   users/{uid}/fcm_tokens/{h} · agents/{id}/fcm_tokens/{h} · admins/{id}/fcm_tokens/{h}
//   = { token, platform, ownerKind: customer|agent|admin, ownerId, updatedAt }
// The push sender (src/notifications/push.js, run by this server and/or functions/) reads them and deletes tokens FCM reports as dead. Apps delete theirs on sign-out
// (DELETE …/push-token); staff sign-out and customer erasure delete them all.
const crypto = require('node:crypto');
const { z } = require('zod');
const { db } = require('../config/firebase');

const MAX_DEVICES = 10;
const OWNER = { customer: 'users', agent: 'agents', admin: 'admins' };
const tokenBody = z.object({ token: z.string().min(20).max(4096).regex(/^[\x21-\x7e]+$/), platform: z.enum(['android', 'ios', 'web']) }).strict();
const deleteBody = z.object({ token: z.string().min(20).max(4096) }).strict();

const col = (kind, id) => db().collection(`${OWNER[kind]}/${id}/fcm_tokens`);
const keyOf = (token) => crypto.createHash('sha256').update(token).digest('hex').slice(0, 40);

async function register(kind, ownerId, raw) {
  const b = tokenBody.parse(raw);
  await col(kind, ownerId).doc(keyOf(b.token)).set({ token: b.token, platform: b.platform, ownerKind: kind, ownerId, updatedAt: new Date() });
  // ponytail: oldest devices beyond MAX_DEVICES are dropped here rather than by a job.
  const extra = (await col(kind, ownerId).orderBy('updatedAt', 'desc').offset(MAX_DEVICES).get()).docs;
  await Promise.all(extra.map((d) => d.ref.delete()));
  return { ok: true };
}

async function unregister(kind, ownerId, raw) {
  const b = deleteBody.parse(raw);
  await col(kind, ownerId).doc(keyOf(b.token)).delete();
  return { ok: true };
}

async function removeAll(kind, ownerId) {
  const snap = await col(kind, ownerId).get();
  await Promise.all(snap.docs.map((d) => d.ref.delete()));
}

module.exports = { register, unregister, removeAll, keyOf, OWNER };
