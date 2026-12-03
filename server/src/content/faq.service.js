// Help content (E14): the FAQ shown in the customer app, in the customer's language, searchable.
//   faq_items/{faq_…} = { faqId, category, question: { en, hi, … }, answer: { en, hi, … }, order, published, version, updatedBy, updatedAt }
// Staff write it; customers only ever see published items. Until staff publish anything, a built-in starter set is served.
const { z } = require('zod');
const { db } = require('../config/firebase');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { dto } = require('../security/dto');
const { newId, ID } = require('../loans/common');
const { LANGUAGES, getPrefs } = require('../compliance/compliance.service');

const CATEGORIES = ['loans', 'payments', 'kyc', 'account', 'privacy', 'other'];

const STARTER = [
  { category: 'loans', question: { en: 'How do I apply for a loan?', hi: 'मैं ऋण के लिए आवेदन कैसे करूं?' }, answer: { en: 'Choose a loan on the home screen, pick an amount and period, then complete your KYC and bank details.', hi: 'होम स्क्रीन पर ऋण चुनें, राशि और अवधि चुनें, फिर KYC और बैंक विवरण पूरे करें।' } },
  { category: 'loans', question: { en: 'How long does approval take?', hi: 'मंज़ूरी में कितना समय लगता है?' }, answer: { en: 'Most applications are reviewed within one working day after your documents are submitted.', hi: 'दस्तावेज़ जमा करने के बाद अधिकतर आवेदन एक कार्य दिवस में देखे जाते हैं।' } },
  { category: 'payments', question: { en: 'How do I pay my instalment?', hi: 'मैं अपनी किस्त कैसे भरूं?' }, answer: { en: 'Open Repayments in the app and tap Pay. You can pay by UPI, card or net banking.', hi: 'ऐप में Repayments खोलें और Pay दबाएं। UPI, कार्ड या नेट बैंकिंग से भुगतान करें।' } },
  { category: 'payments', question: { en: 'Can I close my loan early?', hi: 'क्या मैं ऋण समय से पहले बंद कर सकता हूं?' }, answer: { en: 'Yes. Open your loan and choose early closure to see the exact amount, including any rebate on future interest.', hi: 'हां। अपना ऋण खोलें और जल्दी बंद करें चुनें, भविष्य के ब्याज पर छूट सहित सटीक राशि दिखेगी।' } },
  { category: 'privacy', question: { en: 'How is my data used?', hi: 'मेरे डेटा का उपयोग कैसे होता है?' }, answer: { en: 'Only to run your loan and meet legal requirements. You can review and change your choices under Help and privacy.', hi: 'केवल आपका ऋण चलाने और कानूनी ज़रूरतों के लिए। आप Help and privacy में अपने विकल्प बदल सकते हैं।' } },
  { category: 'account', question: { en: 'How do I raise a complaint?', hi: 'मैं शिकायत कैसे दर्ज करूं?' }, answer: { en: 'Go to Help and privacy, then Complaints. We reply within the time shown on your complaint.', hi: 'Help and privacy में Complaints पर जाएं। हम शिकायत पर दिखाए समय में उत्तर देते हैं।' } },
].map((x, i) => ({ faqId: `starter_${i + 1}`, order: i + 1, ...x }));

const text = z.partialRecord(z.enum(LANGUAGES), z.string().trim().min(1).max(2000)).refine((v) => v.en, { message: 'an English (en) version is required' });
const body = z.object({
  category: z.enum(CATEGORIES), question: text, answer: text, order: z.number().int().min(0).max(10000).default(100),
}).strict();
const adminView = dto({ faqId: true, category: true, question: Object.fromEntries(LANGUAGES.map((l) => [l, true])), answer: Object.fromEntries(LANGUAGES.map((l) => [l, true])), order: true, published: true, version: true, updatedAt: true });

const col = () => db().collection('faq_items');
const idOf = (id) => { if (typeof id !== 'string' || !ID('faq').test(id)) throw new AppError(404, 'NOT_FOUND'); return id; };

async function adminList() {
  const docs = (await col().orderBy('order', 'asc').limit(500).get()).docs.map((d) => d.data());
  return { items: docs.map(adminView) };
}

async function create(adminId, raw) {
  const b = body.parse(raw);
  const faqId = newId('faq');
  const now = new Date();
  await db().runTransaction(async (tx) => {
    tx.create(col().doc(faqId), { faqId, ...b, published: false, version: 1, updatedBy: adminId, createdAt: now, updatedAt: now });
    audit(tx, { type: 'faq_created', uid: adminId, meta: { faqId } });
  });
  return adminView({ faqId, ...b, published: false, version: 1, updatedAt: now });
}

async function replace(adminId, faqId, raw) {
  idOf(faqId);
  const b = body.parse(raw);
  return db().runTransaction(async (tx) => {
    const s = await tx.get(col().doc(faqId));
    if (!s.exists) throw new AppError(404, 'NOT_FOUND');
    const now = new Date();
    const next = { ...s.data(), ...b, version: s.data().version + 1, updatedBy: adminId, updatedAt: now };
    tx.set(col().doc(faqId), next);
    audit(tx, { type: 'faq_updated', uid: adminId, meta: { faqId, version: next.version } });
    return adminView(next);
  });
}

async function setPublished(adminId, faqId, raw) {
  idOf(faqId);
  const b = z.object({ published: z.boolean() }).strict().parse(raw);
  return db().runTransaction(async (tx) => {
    const s = await tx.get(col().doc(faqId));
    if (!s.exists) throw new AppError(404, 'NOT_FOUND');
    tx.update(col().doc(faqId), { published: b.published, version: s.data().version + 1, updatedBy: adminId, updatedAt: new Date() });
    audit(tx, { type: b.published ? 'faq_published' : 'faq_unpublished', uid: adminId, meta: { faqId } });
    return { faqId, published: b.published };
  });
}

const querySchema = z.object({ lang: z.enum(LANGUAGES).optional(), q: z.string().trim().min(2).max(60).optional(), category: z.enum(CATEGORIES).optional() }).strict();

// Customer view: the customer's language (query `lang`, else their saved preference, else English) with English as the fallback.
async function listOwn(uid, query) {
  const f = querySchema.parse(query ?? {});
  const lang = f.lang ?? (await getPrefs(uid)).language;
  const published = (await col().where('published', '==', true).limit(500).get()).docs.map((d) => d.data());
  const source = (published.length ? published : STARTER).sort((a, b) => a.order - b.order);
  const needle = f.q?.toLowerCase();
  const items = source
    .map((x) => ({ faqId: x.faqId, category: x.category, question: x.question[lang] ?? x.question.en, answer: x.answer[lang] ?? x.answer.en }))
    .filter((x) => (!f.category || x.category === f.category) && (!needle || `${x.question} ${x.answer}`.toLowerCase().includes(needle)));
  return { language: lang, categories: CATEGORIES, items };
}

module.exports = { CATEGORIES, adminList, create, replace, setPublished, listOwn };
