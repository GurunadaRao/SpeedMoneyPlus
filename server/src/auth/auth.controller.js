const { z } = require('zod');
const { phone, email, otp, proofId } = require('../lib/validators');
const svc = require('./auth.service');

const verifyBody = z.object({ proofId, otp });
// Strength is enforced by the service (WEAK_PASSWORD names the missing rules); here only a sane type/size bound.
const password = z.string().min(1).max(256);

module.exports = {
  phoneStart: async (req, res) => {
    const b = z.object({ phone, purpose: z.enum(['register', 'reset']) }).parse(req.body);
    res.json({ proofId: await svc.phoneStart(b.phone, b.purpose) });
  },
  phoneVerify: async (req, res) => {
    const b = verifyBody.parse(req.body);
    res.json(await svc.phoneVerify(b.proofId, b.otp));
  },
  phoneResend: async (req, res) => {
    const b = z.object({ proofId, channel: z.enum(['sms', 'voice', 'whatsapp']).optional() }).parse(req.body);
    await svc.phoneResend(b.proofId, b.channel);
    res.json({ ok: true });
  },
  emailStart: async (req, res) => {
    const b = z.object({ phoneProof: proofId, email }).parse(req.body);
    res.json({ proofId: await svc.emailStart(b.phoneProof, b.email) });
  },
  emailResend: async (req, res) => {
    const b = z.object({ proofId }).parse(req.body);
    await svc.emailResend(b.proofId);
    res.json({ ok: true });
  },
  emailVerify: async (req, res) => {
    const b = verifyBody.parse(req.body);
    res.json(await svc.emailVerify(b.proofId, b.otp));
  },
  register: async (req, res) => {
    const b = z.object({ phoneProof: proofId, emailProof: proofId, password }).parse(req.body);
    res.status(201).json(await svc.register(b));
  },
  signInWithResetProof: async (req, res) => {
    const b = z.object({ phoneProof: proofId }).parse(req.body);
    res.json(await svc.signInWithResetProof(b));
  },
  resetPassword: async (req, res) => {
    const b = z.object({ phoneProof: proofId, newPassword: password }).parse(req.body);
    res.json(await svc.resetPassword(b));
  },
};
