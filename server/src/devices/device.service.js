const crypto = require('node:crypto');
const { z } = require('zod');
const { db } = require('../config/firebase');
const config = require('../config');
const { inDays } = require('../lib/ttl');

const deviceSchema = z.object({
  // Optional: server issues a fallback id (decision #6) and returns it to the client to persist.
  deviceId: z.string().regex(/^[A-Za-z0-9._-]{1,128}$/).optional(),
  platform: z.enum(['android', 'ios']),
  model: z.string().trim().max(100),
  osVersion: z.string().trim().max(50),
  appVersion: z.string().trim().max(50),
  fcmToken: z.string().max(4096).optional(),
  biometricCapable: z.boolean().default(false),
  biometricEnabledOnDevice: z.boolean().default(false),
  riskFlags: z.array(z.string().max(30)).max(10).default([]),
});

// Must run before any write in the transaction (reads first). Returns the deviceId used.
// `debounceSec`: skip all writes if this device was seen that recently and the FCM token is unchanged
// (heartbeats fire on every app open; this keeps rapid re-opens from writing two docs each time).
async function upsert(tx, uid, d, event, { debounceSec = 0 } = {}) {
  const deviceId = d.deviceId || `srv_${crypto.randomBytes(12).toString('hex')}`;
  const ref = db().doc(`device_bindings/${uid}/devices/${deviceId}`);
  const snap = await tx.get(ref);
  const now = new Date();
  if (debounceSec && snap.exists) {
    const prev = snap.data();
    const fresh = prev.lastSeenAt && now.getTime() - prev.lastSeenAt.toMillis() < debounceSec * 1000;
    if (fresh && (!d.fcmToken || d.fcmToken === prev.fcmToken)) return deviceId;
  }
  const { fcmToken, ...rest } = d;
  tx.set(ref, {
    ...rest, deviceId,
    ...(fcmToken ? { fcmToken } : {}),
    lastSeenAt: now,
    ...(snap.exists ? {} : { firstSeenAt: now }),
  }, { merge: true });
  // PII-free technical facts only (decision #7). NB: `events` subcollection — the report's
  // `device_events/{uid}/{eventId}` is an invalid (3-segment) Firestore doc path.
  tx.create(db().collection(`device_events/${uid}/events`).doc(), {
    event, deviceId, platform: d.platform, model: d.model, osVersion: d.osVersion, appVersion: d.appVersion, at: now,
    expireAt: inDays(config.policy.deviceEventRetentionDays, now), // TTL field
  });
  return deviceId;
}

async function heartbeat(uid, body) {
  const { event, ...rest } = body;
  const d = deviceSchema.parse(rest);
  return db().runTransaction(async (tx) => ({
    deviceId: await upsert(tx, uid, d, event, { debounceSec: config.policy.heartbeatDebounceSec }),
  }));
}

module.exports = { deviceSchema, upsert, heartbeat };
