// Generated documents (Phase 3 M3/M4): loan agreement, disbursement letter, EMI invoice, No Objection Certificate.
//   documents/{gen_…} = { docId, type, loanId, uid, paymentId|null, receiptNo|null, serial, verifyId, templateVersion,
//       status: pending | rendering | active | failed | revoked, attempts, nextAttemptAt, leaseUntil, lastError,
//       contentHash, sha256, signature, storageId, sizeBytes, generatedAt, revokedAt, revokedBy, revokeReason, createdAt }
// Pipeline: the business transaction queues the record (enqueue, same transaction as the event, so it can never be
// lost or duplicated) → the worker process renders, hashes, signs and stores it (worker.js) → customers and staff get a
// short-lived download link → anyone can check it on the public verification page.
// Immutable: a document is never re-rendered with different data. A reversed payment revokes its receipt (and the
// closure certificate if the loan reopens); a correction is a new document.
const { z } = require('zod');
const { db } = require('../config/firebase');
const config = require('../config');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { newId, ID } = require('../loans/common');
const { TYPES } = require('./compose');
const { VERIFY_ID, newVerifyId, signatureValid, verifyUrl } = require('./signing');
const { getDocStore } = require('./store');

const col = () => db().collection('documents');
const docRef = (id) => col().doc(id);

// Inside the caller's transaction, after its reads. Returns { patch, ids }: `patch` goes into the caller's loan update
// (the per-loan serial counter), `ids` are the new document ids in the order given (callers keep the ones they will
// need to revoke later, so revocation never has to query).
function enqueue(tx, loan, items, now = new Date()) {
  let seq = loan.docSeq || 0;
  const ids = [];
  for (const { type, paymentId = null, receiptNo = null } of items) {
    if (!TYPES[type] || TYPES[type].legacy) throw new Error(`unknown document type ${type}`);
    seq += 1;
    const docId = newId('gen');
    ids.push(docId);
    tx.create(docRef(docId), {
      docId, type, loanId: loan.loanId, uid: loan.uid, paymentId, receiptNo, serial: `SM-${loan.loanId.slice(-8).toUpperCase()}-${String(seq).padStart(3, '0')}`,
      verifyId: newVerifyId(), templateVersion: TYPES[type].version, status: 'pending', attempts: 0, nextAttemptAt: now, leaseUntil: null,
      lastError: null, createdAt: now,
    });
  }
  return { patch: { docSeq: seq }, ids };
}

// Reads (call before any write in the transaction): the documents with these ids that are not revoked yet. Direct
// reads, not a query: a query inside a transaction would lock far more than the documents it returns.
async function readForRevoke(tx, docIds) {
  const ids = docIds.filter(Boolean);
  const snaps = ids.length ? await Promise.all(ids.map((id) => tx.get(docRef(id)))) : [];
  return snaps.filter((s) => s.exists && s.data().status !== 'revoked');
}

function revokeInTx(tx, snaps, { by, reason, now = new Date() }) {
  for (const s of snaps) {
    tx.update(s.ref, { status: 'revoked', revokedAt: now, revokedBy: by, revokeReason: reason });
    audit(tx, { type: 'document_revoked', uid: by, meta: { docId: s.id, loanId: s.data().loanId, docType: s.data().type } });
  }
}

const iso = (v) => (v?.toDate ? v.toDate().toISOString() : v instanceof Date ? v.toISOString() : null);
const READY = ['active', 'revoked'];
// Customers see "preparing" until the file exists; staff see the real state.
const customerView = (d) => ({
  docId: d.docId, type: d.type, title: TYPES[d.type].title, serial: d.serial,
  status: d.status === 'active' || d.status === 'revoked' ? d.status : 'preparing',
  generatedAt: iso(d.generatedAt), revokedAt: iso(d.revokedAt), verifyUrl: READY.includes(d.status) ? verifyUrl(d.verifyId) : null,
});
const staffView = (d) => ({
  ...customerView(d), status: d.status, paymentId: d.paymentId, attempts: d.attempts, lastError: d.lastError ?? null,
  sha256: d.sha256 ?? null, revokeReason: d.revokeReason ?? null, createdAt: iso(d.createdAt), verifyUrl: verifyUrl(d.verifyId),
});

const loanDocs = async (loanId) => (await col().where('loanId', '==', loanId).orderBy('createdAt', 'asc').get()).docs.map((s) => s.data());

async function listOwn(uid, loanId) {
  const loan = (await db().doc(`loans/${loanId}`).get()).data();
  if (!loan || loan.uid !== uid || loan.deletedAt) throw new AppError(404, 'NOT_FOUND');
  return { documents: (await loanDocs(loanId)).map(customerView) };
}

// The file's name, <id>_<type>.pdf: SMLK7Q2M9X4P_e-sign.pdf, SMLK7Q2M9X4P_disbursement.pdf, SMLK7Q2M9X4P_closure.pdf,
// and RC7Q2M9X4PK3HV8_emi-invoice.pdf for an EMI invoice (one per payment, so the invoice number). Ids only, no personal data.
// Invoices queued before receiptNo was stored on the document fall back to the serial.
const fileName = (d) => { const t = TYPES[d.type]; return `${t.by ? d[t.by] ?? d.serial : d.loanId}_${t.file}.pdf`; };

// With a public address (PUBLIC_URL / DEV_PUBLIC_URL) the link points at this server, which serves the file under its
// readable name (serveFile).
async function link(d) {
  const ttl = config.documents.downloadUrlTtlSec;
  const links = require('../files/links'); // lazy: links requires this module back
  const url = links.enabled() ? links.url('gdoc', d.docId, 'GET', ttl) : await getDocStore().signedUrl(d.storageId, ttl);
  return { url, expiresAt: new Date(Date.now() + ttl * 1000).toISOString() };
}

// Behind a signed `gdoc` link (files/links.js): access was checked when the link was issued.
async function serveFile(docId) {
  if (!ID('gen').test(docId)) return null;
  const d = (await docRef(docId).get()).data();
  if (!d?.storageId) return null;
  const buf = await getDocStore().read(d.storageId);
  return buf && { buf, name: fileName(d) };
}

async function downloadOwn(uid, docId) {
  const d = (await docRef(docId).get()).data();
  if (!d || d.uid !== uid) throw new AppError(404, 'NOT_FOUND');
  const loan = (await db().doc(`loans/${d.loanId}`).get()).data();
  if (!loan || loan.deletedAt) throw new AppError(404, 'NOT_FOUND');
  if (d.status === 'revoked') throw new AppError(410, 'DOCUMENT_REVOKED'); // a reversed receipt must not circulate
  if (d.status !== 'active') throw new AppError(409, 'DOCUMENT_NOT_READY');
  return link(d);
}

async function listForLoan(loanId) {
  return { documents: (await loanDocs(loanId)).map(staffView) };
}

// Staff may open any stored file, revoked ones included (records). Audited.
async function downloadStaff(adminId, docId) {
  const d = (await docRef(docId).get()).data();
  if (!d) throw new AppError(404, 'NOT_FOUND');
  if (!d.storageId) throw new AppError(409, 'DOCUMENT_NOT_READY');
  await db().collection('audit_events').add({ type: 'document_downloaded', uid: adminId, meta: { docId, loanId: d.loanId }, at: new Date() });
  return link(d);
}

async function retry(adminId, docId) {
  return db().runTransaction(async (tx) => {
    const snap = await tx.get(docRef(docId));
    if (!snap.exists) throw new AppError(404, 'NOT_FOUND');
    if (snap.data().status !== 'failed') throw new AppError(409, 'DOCUMENT_NOT_FAILED');
    tx.update(snap.ref, { status: 'pending', attempts: 0, nextAttemptAt: new Date(), lastError: null });
    audit(tx, { type: 'document_retry', uid: adminId, meta: { docId, loanId: snap.data().loanId } });
    return staffView({ ...snap.data(), status: 'pending', attempts: 0, lastError: null });
  });
}

const verifyQuery = z.object({ sha256: z.string().regex(/^[a-f0-9]{64}$/i).optional() }).strict();

// Public: is this document genuine? No personal data, nothing about the loan beyond the printed serial. An unknown or
// malformed id is a plain 404 (ids are 128-bit random; the route is rate-limited).
async function verify(verifyId, query) {
  if (typeof verifyId !== 'string' || !VERIFY_ID.test(verifyId)) throw new AppError(404, 'NOT_FOUND');
  const q = verifyQuery.parse(query ?? {});
  const snap = await col().where('verifyId', '==', verifyId).limit(1).get();
  if (snap.empty) throw new AppError(404, 'NOT_FOUND');
  const d = snap.docs[0].data();
  const rendered = Boolean(d.sha256);
  const genuine = rendered && signatureValid(d);
  const out = {
    valid: genuine && d.status === 'active',
    status: !rendered && d.status !== 'revoked' ? 'pending' : genuine || !rendered ? d.status : 'invalid',
    type: d.type, title: TYPES[d.type].title, serial: d.serial,
    issuedAt: iso(d.generatedAt), revokedAt: iso(d.revokedAt), sha256: d.sha256 ?? null, contentHash: d.contentHash ?? null,
  };
  if (q.sha256) out.fileMatches = rendered && q.sha256.toLowerCase() === d.sha256;
  await db().collection('audit_events').add({ type: 'document_verified', uid: 'public', meta: { docId: d.docId, result: out.status, valid: out.valid }, at: new Date() });
  return out;
}

const docIdParam = (v) => {
  if (typeof v !== 'string' || !ID('gen').test(v)) throw new AppError(404, 'NOT_FOUND');
  return v;
};

module.exports = { enqueue, readForRevoke, revokeInTx, listOwn, downloadOwn, listForLoan, downloadStaff, retry, verify, docIdParam, fileName, serveFile };
