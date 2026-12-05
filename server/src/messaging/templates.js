// Message templates (H3–H9): the wording of SMS, email, WhatsApp and voice (IVR) messages, per language.
//   message_templates/{code} = { code, category, variables[], channels: { sms|email|whatsapp|ivr: { <lang>: { body, subject? } } }, version, updatedBy, updatedAt }
// A template stored in Firestore replaces the built-in default of the same code. Text is plain: no markup, no personal data
// beyond the variables a caller passes (amounts and dates). A placeholder is written {{name}} and must be a declared variable.
const { z } = require('zod');
const { db } = require('../config/firebase');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { dto } = require('../security/dto');
const { LANGUAGES } = require('../compliance/compliance.service');

const CHANNELS = ['sms', 'email', 'whatsapp', 'ivr'];
const CATEGORIES = ['transactional', 'payment_reminders', 'loan_updates', 'offers'];
const PLACEHOLDER = /\{\{([a-zA-Z][a-zA-Z0-9]{0,30})\}\}/g;

const DEFAULTS = {
  payment_due_soon: {
    category: 'payment_reminders', variables: ['amount', 'dueDate'],
    channels: {
      sms: { en: { body: 'SpeedMoney Plus: your instalment of {{amount}} is due on {{dueDate}}. Pay in the app to avoid late fees.' }, hi: { body: 'SpeedMoney Plus: आपकी {{amount}} की किस्त {{dueDate}} को देय है। देरी से बचने के लिए ऐप में भुगतान करें।' } },
      whatsapp: { en: { body: 'Reminder: your SpeedMoney Plus instalment of {{amount}} is due on {{dueDate}}.' } },
      email: { en: { subject: 'Your instalment is due on {{dueDate}}', body: 'Your SpeedMoney Plus instalment of {{amount}} is due on {{dueDate}}. You can pay it in the app.' } },
      ivr: { en: { body: 'This is a reminder from SpeedMoney Plus. Your instalment of {{amount}} is due on {{dueDate}}.' } },
    },
  },
  payment_received: {
    category: 'transactional', variables: ['amount', 'receiptNo'],
    channels: {
      sms: { en: { body: 'SpeedMoney Plus: we received {{amount}}. Receipt {{receiptNo}}. Thank you.' }, hi: { body: 'SpeedMoney Plus: हमें {{amount}} प्राप्त हुए। रसीद {{receiptNo}}। धन्यवाद।' } },
      email: { en: { subject: 'Payment received: {{receiptNo}}', body: 'We received your payment of {{amount}}. Your EMI invoice number is {{receiptNo}}.' } },
    },
  },
  loan_disbursed: {
    category: 'transactional', variables: ['amount'],
    channels: { sms: { en: { body: 'SpeedMoney Plus: {{amount}} has been sent to your bank account.' } }, email: { en: { subject: 'Your loan amount was sent', body: '{{amount}} has been sent to your bank account.' } } },
  },
  late_fee_applied: {
    category: 'transactional', variables: ['amount'],
    channels: { sms: { en: { body: 'SpeedMoney Plus: a late fee of {{amount}} was added to an overdue instalment. Open the app for details.' } } },
  },
  promo_offer: {
    category: 'offers', variables: ['offer'],
    channels: { sms: { en: { body: 'SpeedMoney Plus: {{offer}}. Reply STOP in the app settings to opt out.' } }, whatsapp: { en: { body: '{{offer}}' } }, email: { en: { subject: 'An offer from SpeedMoney Plus', body: '{{offer}}' } } },
  },
};

const entry = z.object({ body: z.string().trim().min(1).max(1000), subject: z.string().trim().min(1).max(150).optional() }).strict();
const byLang = z.partialRecord(z.enum(LANGUAGES), entry).refine((v) => v.en, { message: 'every channel needs an English (en) version' });
const templateSchema = z.object({
  category: z.enum(CATEGORIES),
  variables: z.array(z.string().regex(/^[a-zA-Z][a-zA-Z0-9]{0,30}$/)).max(12),
  channels: z.object(Object.fromEntries(CHANNELS.map((c) => [c, byLang.optional()]))).strict()
    .refine((v) => Object.keys(v).length > 0, { message: 'at least one channel' }),
  reason: z.string().trim().min(5).max(300),
}).strict();

function checkPlaceholders(t) {
  for (const [channel, langs] of Object.entries(t.channels)) {
    for (const [lang, e] of Object.entries(langs)) {
      if (channel === 'email' && !e.subject) throw new AppError(422, 'EMAIL_NEEDS_SUBJECT', undefined, { language: lang });
      if (channel === 'sms' && e.body.length > 640) throw new AppError(422, 'SMS_TOO_LONG', undefined, { language: lang });
      for (const text of [e.body, e.subject ?? '']) {
        for (const m of text.matchAll(PLACEHOLDER)) if (!t.variables.includes(m[1])) throw new AppError(422, 'UNKNOWN_VARIABLE', undefined, { variable: m[1] });
      }
    }
  }
}

const view = dto({ code: true, category: true, variables: [true], version: true, source: true, updatedAt: true, channels: Object.fromEntries(CHANNELS.map((c) => [c, Object.fromEntries(LANGUAGES.map((l) => [l, { body: true, subject: true }]))])) });

async function get(code) {
  if (typeof code !== 'string' || !/^[a-z][a-z0-9_]{2,40}$/.test(code)) throw new AppError(404, 'UNKNOWN_TEMPLATE');
  const s = await db().doc(`message_templates/${code}`).get();
  if (s.exists) return { ...s.data(), source: 'custom' };
  if (DEFAULTS[code]) return { code, ...DEFAULTS[code], version: 0, source: 'default' };
  throw new AppError(404, 'UNKNOWN_TEMPLATE');
}

async function list() {
  const custom = (await db().collection('message_templates').get()).docs.map((d) => ({ ...d.data(), source: 'custom' }));
  const have = new Set(custom.map((t) => t.code));
  const defaults = Object.entries(DEFAULTS).filter(([code]) => !have.has(code)).map(([code, t]) => ({ code, ...t, version: 0, source: 'default' }));
  return { templates: [...custom, ...defaults].sort((a, b) => a.code.localeCompare(b.code)).map(view) };
}

async function upsert(adminId, code, raw) {
  const { reason, ...b } = templateSchema.parse(raw);
  if (!/^[a-z][a-z0-9_]{2,40}$/.test(code)) throw new AppError(404, 'UNKNOWN_TEMPLATE');
  checkPlaceholders(b);
  const ref = db().doc(`message_templates/${code}`);
  const version = await db().runTransaction(async (tx) => {
    const cur = await tx.get(ref);
    const v = (cur.exists ? cur.data().version : 0) + 1;
    const now = new Date();
    tx.set(ref, { code, ...b, version: v, updatedBy: adminId, updatedAt: now });
    audit(tx, { type: 'message_template_set', uid: adminId, meta: { code, version: v, reason } });
    return v;
  });
  return view({ code, ...b, version, source: 'custom' });
}

const clean = (v) => String(v).replace(/[\r\n\t]+/g, ' ').slice(0, 120); // a variable can never add lines (header or script injection)
const fill = (text, vars, declared) => text.replace(PLACEHOLDER, (_m, k) => {
  if (!declared.includes(k) || vars[k] === undefined || vars[k] === null) throw new AppError(422, 'MISSING_VARIABLE', undefined, { variable: k });
  return clean(vars[k]);
});

// Pure. language falls back to English; throws when the channel has no text.
function render(template, channel, language, vars = {}) {
  const langs = template.channels[channel];
  if (!langs) throw new AppError(422, 'CHANNEL_NOT_IN_TEMPLATE');
  const lang = langs[language] ? language : 'en';
  const e = langs[lang];
  return { language: lang, body: fill(e.body, vars, template.variables), ...(e.subject ? { subject: fill(e.subject, vars, template.variables) } : {}) };
}

const previewSchema = z.object({ channel: z.enum(CHANNELS), language: z.enum(LANGUAGES).default('en'), vars: z.record(z.string(), z.union([z.string(), z.number()])).default({}) }).strict();
async function preview(code, raw) {
  const b = previewSchema.parse(raw);
  return render(await get(code), b.channel, b.language, b.vars);
}

module.exports = { CHANNELS, CATEGORIES, DEFAULTS, get, list, upsert, render, preview };
