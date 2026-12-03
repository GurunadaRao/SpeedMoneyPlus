const { z } = require('zod');
const { db } = require('../../config/firebase');

const schema = z.object({
  line1: z.string().trim().min(3).max(120),
  line2: z.string().trim().max(120).optional().default(''),
  city: z.string().trim().min(2).max(60),
  state: z.string().trim().min(2).max(60),
  pincode: z.string().regex(/^[1-9]\d{5}$/),
  country: z.literal('IN').default('IN'),
});

module.exports = {
  schema,
  async apply({ tx, uid, now }, address) {
    tx.update(db().doc(`users/${uid}`), { address, updatedAt: now });
  },
};
