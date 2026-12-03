const { z } = require('zod');
const { db } = require('../../config/firebase');
const config = require('../../config');
const { ageOn } = require('../../lib/age');

const name = z.string().trim().min(1).max(50).regex(/^\p{L}[\p{L} .'-]*$/u);

// A real calendar date, and an age the lender can serve (same 21–80 rule as a loan application, checked on India's date).
const dob = z
  .string()
  .regex(/^\d{4}-\d{2}-\d{2}$/)
  .refine((s) => {
    const d = new Date(`${s}T00:00:00Z`);
    return !Number.isNaN(d.getTime()) && d.toISOString().startsWith(s);
  }, 'invalid dob')
  .refine((s) => {
    const age = ageOn(s);
    return age !== null && age >= config.policy.minApplicantAge && age <= config.policy.maxApplicantAge;
  }, 'age not eligible');

const schema = z.object({
  firstName: name,
  lastName: name,
  dob,
  gender: z.enum(['male', 'female', 'other', 'prefer_not_to_say']),
});

module.exports = {
  schema,
  async apply({ tx, uid, now }, p) {
    tx.update(db().doc(`users/${uid}`), { ...p, updatedAt: now });
  },
};
