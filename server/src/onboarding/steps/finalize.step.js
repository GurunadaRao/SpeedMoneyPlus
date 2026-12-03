const { z } = require('zod');
const { db } = require('../../config/firebase');
const { deviceSchema, upsert } = require('../../devices/device.service');

module.exports = {
  schema: z.object({ device: deviceSchema }),
  async apply({ tx, uid, session, now }, { device }) {
    // Device upsert reads first, so it must come before any write here.
    const deviceId = await upsert(tx, uid, device, 'finalize');
    tx.update(db().doc(`users/${uid}`), {
      biometricEnabled: !!session.steps?.biometric?.enabled,
      accountStatus: 'pending_kyc',
      onboardingCompletedAt: now,
      updatedAt: now,
    });
    return { response: { deviceId } };
  },
};
