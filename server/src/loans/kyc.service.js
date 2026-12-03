// KYC submission: signed uploads → inspect what was really uploaded → encrypted identifiers + document records.
//   loan_documents/{doc_…} = { docId, loanId, uid, kind, fileRef, mime, sizeBytes, sha256, state: submitted|returned|accepted|superseded,
//     purgePending, createdAt }
//   loan_pii/{loanId}      = { loanId, uid, aadhaar, pan, [bankAccount], createdAt, updatedAt }  — every value is an encrypted token
// The loan itself only ever carries masked forms (last 4). The server decides the file type from its bytes, never from
// what the client claims, and computes the SHA-256 itself.
const crypto = require('node:crypto');
const { z } = require('zod');
const { db } = require('../config/firebase');
const config = require('../config');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const idempotency = require('../lib/idempotency');
const { notifyAdmins } = require('../lib/notify');
const { bump } = require('../lib/versioned');
const { aadhaar, pan } = require('../lib/validators');
const risk = require('../risk/risk.service');
const { getPii } = require('../security/pii');
const { maskAadhaar, maskPan } = require('../security/mask');
const { getFileStore } = require('./filestore');
const { newId, loanRef, timeline, sha256, piiContext } = require('./common');
const { customerLoan } = require('./dto');
const { ownedLoan } = require('./application.service');

const IMAGES = ['image/jpeg', 'image/png'];
const ANY = [...IMAGES, 'application/pdf'];
const KIND_MIME = { aadhaar: ANY, pan: ANY, selfie: IMAGES, signature: IMAGES, asset: ANY };
const KINDS = Object.keys(KIND_MIME);

const MAGIC = [
  ['image/jpeg', (b) => b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff],
  ['image/png', (b) => b.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))],
  ['application/pdf', (b) => b.subarray(0, 5).toString('latin1') === '%PDF-'],
];
const sniff = (buf) => MAGIC.find(([, is]) => is(buf))?.[0] ?? null;

// Storage layout: one folder per document kind under kyc/ (Cloudinary: speedmoney/kyc/…). The name says whose file it
// is through IDs only — customer uid, loan id, kind, UTC upload time, 128 random bits — so any file traces back to the
// person through our database, while the name itself carries no personal data (no name, phone or ID number).
const FOLDERS = { aadhaar: 'aadhaar', pan: 'pan', selfie: 'selfies', signature: 'signatures', asset: 'assets' };
const stamp = (d) => d.toISOString().replace(/[-:]/g, '').replace(/\.\d{3}Z$/, 'Z'); // 20261203T101500Z
const newFileRef = (uid, loanId, kind, now = new Date()) =>
  `kyc/${FOLDERS[kind]}/${uid}_${loanId}_${kind}_${stamp(now)}_${crypto.randomBytes(16).toString('hex')}`;
const fileRefPattern = (loanId, kind) =>
  new RegExp(`^kyc/${FOLDERS[kind]}/[A-Za-z0-9_-]{1,128}_${loanId}_${kind}_\\d{8}T\\d{6}Z_[a-f0-9]{32}$`);

const signSchema = z.object({ kind: z.enum(KINDS), mime: z.string().max(40), sizeBytes: z.number().int().min(1) }).strict();
const fileRef = z.object({ fileRef: z.string().max(200) }).strict();
const kycSchema = z.object({
  aadhaarNumber: aadhaar, panNumber: pan,
  documents: z.object({ aadhaar: fileRef, pan: fileRef, selfie: fileRef, signature: fileRef, asset: fileRef.optional() }).strict(),
}).strict();

// A signed upload URL for ONE object whose name the server chose (unguessable, bound to this loan and kind).
async function signUpload(uid, loanId, raw) {
  const b = signSchema.parse(raw);
  const loan = await ownedLoan(uid, loanId);
  if (loan.status !== 'UNDER_REVIEW') throw new AppError(409, 'NOT_ACCEPTING_DOCUMENTS');
  if (b.kind === 'asset' && !loan.assetDocRequired) throw new AppError(422, 'ASSET_NOT_REQUIRED');
  if (!KIND_MIME[b.kind].includes(b.mime)) throw new AppError(422, 'UNSUPPORTED_FILE_TYPE');
  if (b.sizeBytes > config.policy.maxUploadBytes) throw new AppError(422, 'FILE_TOO_LARGE');
  const ref = newFileRef(uid, loanId, b.kind);
  const upload = await getFileStore().signUpload({ fileRef: ref, mime: b.mime, maxBytes: config.policy.maxUploadBytes });
  return { fileRef: ref, upload, expiresInSec: config.policy.uploadUrlTtlSec };
}

// Look at the stored object itself: it must exist, be small enough, and really be a JPEG/PNG/PDF allowed for this kind.
async function inspect(loanId, kind, ref) {
  if (!fileRefPattern(loanId, kind).test(ref)) throw new AppError(422, 'INVALID_FILE_REF');
  const buf = await getFileStore().read(ref, config.policy.maxUploadBytes);
  if (!buf || !buf.length) throw new AppError(422, 'FILE_NOT_UPLOADED');
  const mime = sniff(buf);
  if (!mime || !KIND_MIME[kind].includes(mime)) throw new AppError(422, 'UNSUPPORTED_FILE_TYPE');
  return { kind, fileRef: ref, mime, sizeBytes: buf.length, sha256: sha256(buf) };
}

const docRecord = (loan, c, now) => {
  const docId = newId('doc');
  return [docId, { docId, loanId: loan.loanId, uid: loan.uid, kind: c.kind, fileRef: c.fileRef, mime: c.mime, sizeBytes: c.sizeBytes, sha256: c.sha256, state: 'submitted', purgePending: false, createdAt: now }];
};

async function submitKyc(uid, loanId, raw, idemKey) {
  const b = kycSchema.parse(raw);
  const stored = await idempotency.peek(uid, idemKey, raw);
  if (stored !== undefined) return stored; // a retry of a request that already succeeded
  const pre = await ownedLoan(uid, loanId);
  if (pre.status !== 'UNDER_REVIEW') throw new AppError(409, 'NOT_ACCEPTING_DOCUMENTS');
  if (pre.checklist.documentsSubmitted) throw new AppError(409, 'ALREADY_SUBMITTED');
  if (pre.assetDocRequired && !b.documents.asset) throw new AppError(422, 'ASSET_DOC_REQUIRED');
  if (!pre.assetDocRequired && b.documents.asset) throw new AppError(422, 'ASSET_NOT_REQUIRED');

  const checked = await Promise.all(Object.entries(b.documents).map(([kind, d]) => inspect(loanId, kind, d.fileRef)));
  if (new Set(checked.map((c) => c.sha256)).size !== checked.length) throw new AppError(422, 'DUPLICATE_DOCUMENT'); // one picture can't serve as two documents

  const pii = getPii();
  const tokens = { aadhaar: pii.encrypt(b.aadhaarNumber, piiContext(loanId, 'aadhaar')), pan: pii.encrypt(b.panNumber, piiContext(loanId, 'pan')) };

  const response = await db().runTransaction(async (tx) => {
    const idem = await idempotency.begin(tx, uid, idemKey, raw);
    if (idem.replay !== undefined) return idem.replay;
    const snap = await tx.get(loanRef(loanId));
    if (!snap.exists || snap.data().uid !== uid) throw new AppError(404, 'NOT_FOUND');
    const loan = snap.data();
    if (loan.status !== 'UNDER_REVIEW') throw new AppError(409, 'NOT_ACCEPTING_DOCUMENTS');
    if (loan.checklist.documentsSubmitted) throw new AppError(409, 'ALREADY_SUBMITTED');
    const now = new Date();

    for (const c of checked) { const [id, rec] = docRecord(loan, c, now); tx.create(db().collection('loan_documents').doc(id), rec); }
    tx.create(db().doc(`loan_pii/${loanId}`), { loanId, uid, ...tokens, createdAt: now, updatedAt: now });
    const patch = {
      kyc: { aadhaarMasked: maskAadhaar(b.aadhaarNumber), panMasked: maskPan(b.panNumber), submittedAt: now },
      'checklist.documentsSubmitted': true,
    };
    const version = bump(tx, loanRef(loanId), loan, patch, { now });
    timeline(tx, loanId, 'documents_submitted', 'Identity documents submitted', now);
    audit(tx, { type: 'kyc_submitted', uid, meta: { loanId, documents: checked.map((c) => c.kind) } });
    notifyAdmins(tx, { type: 'kyc_submitted', requestId: loanId, title: 'Documents submitted', body: 'A loan application has new documents to review.' });
    const response = customerLoan({ ...loan, kyc: patch.kyc, checklist: { ...loan.checklist, documentsSubmitted: true }, version, updatedAt: now });
    idempotency.finish(tx, idem, uid, response, now);
    return response;
  });
  await risk.assessQuietly(loanId, 'kyc'); // fraud signals for the reviewer; never fails the customer's request
  return response;
}

module.exports = { signUpload, submitKyc, inspect, docRecord, piiContext, KINDS, KIND_MIME, newFileRef, fileRefPattern, sniff };
