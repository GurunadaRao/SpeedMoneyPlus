// Notary documents: scanned affidavits, notarised agreements etc. that the office keeps UNDER a customer. Admin-only —
// customers and agents have no route to them, and Firestore rules deny every client read of this collection.
//   notary_documents/{nd_…} = { docId, uid, title, category, note|null, fileRef, mime, sizeBytes, sha256, uploadedBy,
//                               createdAt, removedAt|null, removedBy|null, removeReason|null }
// Files live in the private file store (Cloudinary in production: speedmoney/notary/<uid>_<docId>_<utc>_<random>); the
// name carries ids only, so a file traces back to the customer through our records, never through personal data.
// Flow: sign (a signed upload link for a name the server chose) → the app uploads → create (the server reads the stored
// bytes, decides the file type itself, computes the SHA-256, and records it). Nothing is ever hard-deleted: "remove"
// hides a record from the list but keeps the file and an audit trail.
const crypto = require('node:crypto');
const { z } = require('zod');
const { db } = require('../config/firebase');
const config = require('../config');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { getFileStore } = require('../loans/filestore');
const { newId, ID, sha256 } = require('../loans/common');
const { sniff } = require('../loans/kyc.service');

const CATEGORIES = ['affidavit', 'agreement', 'power_of_attorney', 'indemnity_bond', 'declaration', 'other'];
const MIMES = ['application/pdf', 'image/jpeg', 'image/png'];
const UID = /^[A-Za-z0-9_-]{6,128}$/;
const col = () => db().collection('notary_documents');
const stamp = (d) => d.toISOString().replace(/[-:]/g, '').replace(/\.\d{3}Z$/, 'Z');

const signSchema = z.object({ mime: z.enum(MIMES), sizeBytes: z.number().int().min(1) }).strict();
const createSchema = z.object({
  docId: z.string().regex(ID('nd')),
  fileRef: z.string().max(220),
  title: z.string().trim().min(3).max(100),
  category: z.enum(CATEGORIES),
  note: z.string().trim().max(300).optional(),
}).strict();
const removeSchema = z.object({ reason: z.string().trim().min(5).max(200) }).strict();

const view = (d) => ({
  docId: d.docId, uid: d.uid, title: d.title, category: d.category, note: d.note ?? null, mime: d.mime, sizeBytes: d.sizeBytes,
  uploadedBy: d.uploadedBy, createdAt: d.createdAt.toDate ? d.createdAt.toDate().toISOString() : d.createdAt.toISOString(),
});
const fileRefPattern = (uid, docId) => new RegExp(`^notary/${uid}_${docId}_\\d{8}T\\d{6}Z_[a-f0-9]{32}$`);

// `forNew`: adding papers to an erased customer is refused. Existing papers stay readable and removable: like loan
// and KYC records they are kept when a customer is erased (legal records); erasure clears the personal profile only.
async function assertCustomer(uid, { forNew = false } = {}) {
  if (typeof uid !== 'string' || !UID.test(uid)) throw new AppError(404, 'NOT_FOUND');
  const u = (await db().doc(`users/${uid}`).get()).data();
  if (!u || u.role !== 'customer') throw new AppError(404, 'NOT_FOUND');
  if (forNew && u.accountStatus === 'erased') throw new AppError(409, 'ACCOUNT_ERASED');
}

// A signed upload link for ONE object whose name the server picked (bound to this customer and a new document id).
async function sign(uid, raw) {
  const b = signSchema.parse(raw);
  await assertCustomer(uid, { forNew: true });
  if (b.sizeBytes > config.policy.maxUploadBytes) throw new AppError(422, 'FILE_TOO_LARGE');
  const docId = newId('nd');
  const fileRef = `notary/${uid}_${docId}_${stamp(new Date())}_${crypto.randomBytes(16).toString('hex')}`;
  const upload = await getFileStore().signUpload({ fileRef, mime: b.mime, maxBytes: config.policy.maxUploadBytes });
  return { docId, fileRef, upload, expiresInSec: config.policy.uploadUrlTtlSec };
}

async function create(adminId, uid, raw) {
  const b = createSchema.parse(raw);
  await assertCustomer(uid, { forNew: true });
  if (!fileRefPattern(uid, b.docId).test(b.fileRef)) throw new AppError(422, 'INVALID_FILE_REF'); // not this customer's, not this document's
  const buf = await getFileStore().read(b.fileRef, config.policy.maxUploadBytes);
  if (!buf || !buf.length) throw new AppError(422, 'FILE_NOT_UPLOADED');
  const mime = sniff(buf);
  if (!mime || !MIMES.includes(mime)) throw new AppError(422, 'UNSUPPORTED_FILE_TYPE');
  const now = new Date();
  const doc = {
    docId: b.docId, uid, title: b.title, category: b.category, note: b.note ?? null, fileRef: b.fileRef, mime, sizeBytes: buf.length,
    sha256: sha256(buf), uploadedBy: adminId, createdAt: now, removedAt: null, removedBy: null, removeReason: null,
  };
  return db().runTransaction(async (tx) => {
    const ref = col().doc(b.docId);
    const existing = await tx.get(ref);
    if (existing.exists) { // the same request sent again: same answer, nothing written twice
      if (existing.data().fileRef !== b.fileRef) throw new AppError(409, 'ALREADY_EXISTS');
      return view(existing.data());
    }
    tx.create(ref, doc);
    audit(tx, { type: 'notary_uploaded', uid: adminId, meta: { customerUid: uid, docId: b.docId, category: b.category, sizeBytes: buf.length } });
    return view(doc);
  });
}

async function list(uid) {
  await assertCustomer(uid);
  const snap = await col().where('uid', '==', uid).orderBy('createdAt', 'desc').limit(200).get();
  return { documents: snap.docs.map((d) => d.data()).filter((d) => !d.removedAt).map(view) };
}

// A short-lived link to the stored file. The access is recorded first: no audit record, no link.
async function link(adminId, docId) {
  if (!ID('nd').test(docId)) throw new AppError(404, 'NOT_FOUND');
  const d = (await col().doc(docId).get()).data();
  if (!d || d.removedAt) throw new AppError(404, 'NOT_FOUND');
  await db().collection('audit_events').add({ type: 'notary_viewed', uid: adminId, meta: { customerUid: d.uid, docId }, at: new Date() });
  const ttl = config.policy.documentUrlTtlSec;
  return { url: await getFileStore().signedReadUrl(d.fileRef, ttl), expiresInSec: ttl };
}

async function remove(adminId, docId, raw) {
  const b = removeSchema.parse(raw);
  if (!ID('nd').test(docId)) throw new AppError(404, 'NOT_FOUND');
  await db().runTransaction(async (tx) => {
    const ref = col().doc(docId);
    const d = (await tx.get(ref)).data();
    if (!d || d.removedAt) throw new AppError(404, 'NOT_FOUND');
    tx.update(ref, { removedAt: new Date(), removedBy: adminId, removeReason: b.reason });
    audit(tx, { type: 'notary_removed', uid: adminId, meta: { customerUid: d.uid, docId, reason: b.reason } });
  });
  return { ok: true };
}

module.exports = { sign, create, list, link, remove, CATEGORIES, MIMES };
