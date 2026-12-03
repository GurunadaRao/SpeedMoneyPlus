// Integrity of generated documents (Phase 3 M4.2, decision D-F: HMAC).
//   contentHash  SHA-256 of the canonical JSON of the data printed on the document. It is printed in the footer: a hash
//                of the PDF itself cannot be printed inside that same PDF (printing it would change the bytes).
//   sha256       SHA-256 of the stored PDF bytes. Anyone holding the file can hash it and compare on the verify page.
//   signature    HMAC-SHA256 (DOC_SIGNING_SECRET) over the record's identity and both hashes. Our verifier recomputes
//                it, so a document record edited in the database (or invented) is detected.
//   verifyId     128 random bits (base64url) in the QR code. Unguessable, unlike the printed serial.
const crypto = require('node:crypto');
const config = require('../config');
const { hashBody } = require('../lib/idempotency');

const contentHash = (data) => hashBody(data); // canonical (sorted-key) JSON → SHA-256 hex
const sha256 = (buf) => crypto.createHash('sha256').update(buf).digest('hex');
const newVerifyId = () => crypto.randomBytes(16).toString('base64url');
const VERIFY_ID = /^[A-Za-z0-9_-]{22}$/;

const signedText = (d) => [d.docId, d.verifyId, d.type, d.loanId, d.serial, d.contentHash, d.sha256].join('\n');
const sign = (d, secret = config.documents.signingSecret) => crypto.createHmac('sha256', secret).update(signedText(d)).digest('hex');

function signatureValid(d, secret = config.documents.signingSecret) {
  if (typeof d.signature !== 'string' || !/^[a-f0-9]{64}$/.test(d.signature)) return false;
  return crypto.timingSafeEqual(Buffer.from(sign(d, secret), 'hex'), Buffer.from(d.signature, 'hex'));
}

const verifyUrl = (verifyId) => `${config.documents.verifyBaseUrl}/r/${verifyId}`;

module.exports = { contentHash, sha256, newVerifyId, VERIFY_ID, sign, signatureValid, verifyUrl };
