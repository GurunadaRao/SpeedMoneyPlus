// Loan-flow helpers shared by the integration tests: build a product, apply, upload files, submit KYC.
const crypto = require('node:crypto');
const assert = require('node:assert');
const verhoeff = require('../../src/lib/verhoeff');
const { getFileStore } = require('../../src/loans/filestore');
const { uniq, idem, productBody } = require('./emu');

// A structurally valid Aadhaar (Verhoeff check digit) and PAN — made-up values, not real people.
const AADHAAR = (() => { const base = '99994105705'; return base + verhoeff.checkDigit(base); })();
const PAN = 'ABCPE1234F';
const BANK = { accountHolderName: 'Priya Sharma', accountNumber: '50100123456789', ifsc: 'HDFC0001234' };

const jpeg = (tag = crypto.randomBytes(6).toString('hex')) => Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.from(`jpeg-${tag}`)]);
const png = (tag = crypto.randomBytes(6).toString('hex')) => Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.from(`png-${tag}`)]);
const pdf = (tag = crypto.randomBytes(6).toString('hex')) => Buffer.from(`%PDF-1.4 ${tag}`);

const applyBody = (productId, over = {}) => ({
  productId, principalPaise: 1_000_000, tenureMonths: 6, frequency: 'monthly',
  employmentType: 'salaried', monthlyIncomePaise: 4_200_000, employerName: 'Acme Textiles Pvt Ltd', employerAddress: '12 MG Road, Pune',
  nominee: { name: 'Rahul Sharma', phone: '9876501234', relationship: 'spouse' }, ...over,
});

async function newProduct(h, adm, over = {}) {
  return h.expect(await h.api('POST', '/api/admin/loan-products', { token: adm.token, headers: idem(), body: productBody({ title: `Test ${uniq('p')}`, ...over }) }), 201);
}

async function applied(h, cust, productId, over = {}) {
  return h.expect(await h.api('POST', '/api/loans', { token: cust.token, headers: idem(), body: applyBody(productId, over) }), 201);
}

// Sign through the API, then "upload" the bytes the way the client would (here: straight into the in-memory store).
async function upload(h, cust, loanId, kind, bytes, mime = 'image/jpeg') {
  const s = h.expect(await h.api('POST', `/api/loans/${loanId}/uploads/sign`, { token: cust.token, body: { kind, mime, sizeBytes: bytes.length } }), 201);
  await getFileStore().put(s.fileRef, bytes);
  return s.fileRef;
}

async function kycBody(h, cust, loanId, { withAsset = false, ...over } = {}) {
  const documents = {
    aadhaar: { fileRef: await upload(h, cust, loanId, 'aadhaar', jpeg()) },
    pan: { fileRef: await upload(h, cust, loanId, 'pan', png(), 'image/png') },
    selfie: { fileRef: await upload(h, cust, loanId, 'selfie', jpeg()) },
    signature: { fileRef: await upload(h, cust, loanId, 'signature', png(), 'image/png') },
    ...(withAsset ? { asset: { fileRef: await upload(h, cust, loanId, 'asset', pdf(), 'application/pdf') } } : {}),
  };
  return { aadhaarNumber: AADHAAR, panNumber: PAN, documents, ...over };
}

async function submittedKyc(h, cust, loanId, opts) {
  return h.expect(await h.api('POST', `/api/loans/${loanId}/kyc`, { token: cust.token, body: await kycBody(h, cust, loanId, opts) }), 200);
}

// Walk a loan forward. Each helper returns once its stage is complete, using real endpoints and real staff accounts.
async function approvedLoan(h, adm, cust, productId, over = {}) {
  const loan = await applied(h, cust, productId, over);
  await submittedKyc(h, cust, loan.loanId);
  h.expect(await h.api('POST', `/api/admin/loans/${loan.loanId}/approve`, { token: adm.token, body: {} }), 200);
  return loan.loanId;
}

async function bankVerifiedLoan(h, adm, cust, productId, verifier = adm, over = {}) {
  const loanId = await approvedLoan(h, adm, cust, productId, over);
  h.expect(await h.api('POST', `/api/loans/${loanId}/bank`, { token: cust.token, body: BANK }), 200);
  h.expect(await h.api('POST', `/api/admin/loans/${loanId}/verify-bank`, { token: verifier.token, body: {} }), 200);
  return loanId;
}

async function signedLoan(h, adm, cust, productId, verifier = adm, { emiStart = 'next_month', ...over } = {}) {
  const loanId = await bankVerifiedLoan(h, adm, cust, productId, verifier, over);
  h.config.devOtpBypass = true; // OTP is 123456, no SMS
  // When EMIs start is part of what is signed (the office's EMI day, this month or next): choose it first.
  let { kfsHash } = h.expect(await h.api('POST', `/api/loans/${loanId}/emi-start`, { token: cust.token, body: { start: emiStart } }), 200);
  // The KFS freezes the lending policy and grievance officer (one shared config doc). Test files running in parallel
  // change that doc, so the terms can change between reading and signing: like the app, re-read and sign again.
  const changed = (r) => r.status === 409 && r.body?.error?.code === 'KFS_CHANGED';
  for (let attempt = 1; ; attempt += 1) {
    const start = await h.api('POST', `/api/loans/${loanId}/esign/start`, { token: cust.token, body: { kfsHash } });
    const res = changed(start) ? start
      : await h.api('POST', `/api/loans/${loanId}/esign/verify`, { token: cust.token, body: { kfsHash, proofId: h.expect(start, 201).proofId, otp: '123456' } });
    if (!changed(res) || attempt === 3) {
      h.expect(res, 200);
      return loanId;
    }
    kfsHash = h.expect(await h.api('GET', `/api/loans/${loanId}/kfs`, { token: cust.token }), 200).kfsHash;
  }
}

// A disbursed (ACTIVE) loan. Three different admins play the three roles the separation-of-duties rules require.
async function activeLoan(h, { starter, confirmer, verifier }, cust, productId, over = {}) {
  const loanId = await signedLoan(h, verifier, cust, productId, verifier, over);
  const net = h.expect(await h.api('GET', `/api/loans/${loanId}`, { token: cust.token }), 200).quote.netDisbursalPaise;
  h.expect(await h.api('POST', `/api/admin/loans/${loanId}/disbursement/start`, { token: starter.token, body: {} }), 200);
  const utr = `U${Date.now()}${crypto.randomBytes(4).toString('hex')}`.toUpperCase();
  h.expect(await h.api('POST', `/api/admin/loans/${loanId}/disbursement/confirm`, { token: confirmer.token, body: { utr, amountPaise: net } }), 200);
  return loanId;
}

// No response, log line or audit record may contain these (identifiers that must stay encrypted at rest).
function assertNoLeak(value, needles = [AADHAAR, PAN, BANK.accountNumber]) {
  const s = typeof value === 'string' ? value : JSON.stringify(value);
  for (const n of needles) assert.ok(!s.includes(n), `leaked ${n.slice(0, 4)}…`);
}

module.exports = { AADHAAR, PAN, BANK, jpeg, png, pdf, applyBody, newProduct, applied, upload, kycBody, submittedKyc, approvedLoan, bankVerifiedLoan, signedLoan, activeLoan, assertNoLeak };
