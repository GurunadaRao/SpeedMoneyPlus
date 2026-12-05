const { z } = require('zod');
const verhoeff = require('./verhoeff');

// Indian mobile → E.164 "+91XXXXXXXXXX"
const phone = z
  .string()
  .transform((s) => s.replace(/[\s-]/g, ''))
  .pipe(z.string().regex(/^(\+?91)?[6-9]\d{9}$/, 'invalid phone'))
  .transform((s) => `+91${s.slice(-10)}`);

const email = z.string().trim().toLowerCase().pipe(z.email().max(254));
const otp = z.string().regex(/^\d{4,8}$/);
const proofId = z.string().regex(/^prf_[a-f0-9]{32}$/);

const toMsg91Identifier = (e164) => e164.replace(/^\+/, '');

// Identity and bank identifiers. Each normalises (spaces, case) and then validates the exact shape.
const aadhaar = z
  .string()
  .transform((s) => s.replace(/[\s-]/g, ''))
  .pipe(z.string().regex(/^[2-9]\d{11}$/, 'invalid aadhaar').refine(verhoeff.isValid, 'invalid aadhaar'));
// 4th letter = holder type (P individual, C company, H HUF, F firm, A AOP, T trust, B BOI, L local authority, J juridical, G govt, K krishi)
const pan = z.string().trim().toUpperCase().pipe(z.string().regex(/^[A-Z]{3}[ABCFGHJKLPT][A-Z]\d{4}[A-Z]$/, 'invalid pan'));
const ifsc = z.string().trim().toUpperCase().pipe(z.string().regex(/^[A-Z]{4}0[A-Z0-9]{6}$/, 'invalid ifsc'));
const bankAccount = z.string().trim().pipe(z.string().regex(/^\d{9,18}$/, 'invalid account number'));

// A person's name as typed (letters, spaces, dot, apostrophe, hyphen): nominee, referrer.
const personName = z.string().trim().min(3).max(60).regex(/^\p{L}[\p{L} .'-]*$/u);

module.exports = { personName, phone, email, otp, proofId, toMsg91Identifier, aadhaar, pan, ifsc, bankAccount };
