// Turns a queued document into printable HTML (Phase 3 M3.1/M3.2, M4.1). Pure apart from the Firestore reads in
// loadFields(): the printed values come only from stored records, and everything printed is covered by contentHash.
// Templates are versioned files: templates/{type}.{version}.html inside templates/layout.{version}.html.
const fs = require('node:fs');
const path = require('node:path');
const { db } = require('../config/firebase');
const { contentHash, sha256 } = require('./signing');
const { COMPANY, logoDataUri, companySignature } = require('./company');
const { sanctionBlocks } = require('./sanction');

// `file`: the document-type part of its file name (document.service fileName).
// `by`: the document field that names the file instead of the loan number (one invoice per payment).
const TYPES = {
  sanction_letter: { title: 'Sanction Letter', version: 'v2', file: 'sanction-letter' },
  disbursement_invoice: { title: 'Disbursement Invoice', version: 'v2', file: 'disbursement-invoice' },
  emi_invoice: { title: 'EMI Invoice', version: 'v2', file: 'emi-invoice', by: 'receiptNo' },
  noc: { title: 'No Objection Certificate', version: 'v2', file: 'noc' },
  // Issued before the rename: still listed, downloaded and verified as they were, never queued again.
  agreement: { title: 'Loan Agreement', version: 'v2', file: 'e-sign', legacy: true },
  disbursement_letter: { title: 'Disbursement Letter', version: 'v2', file: 'disbursement', legacy: true },
  disbursement_certificate: { title: 'Disbursement Certificate', version: 'v2', file: 'disbursement', legacy: true },
  receipt: { title: 'Payment Receipt', version: 'v2', file: 'emi', by: 'receiptNo', legacy: true },
  closure_certificate: { title: 'Loan Closure Certificate', version: 'v2', file: 'closure', legacy: true },
};

const templates = new Map();
const template = (name) => {
  if (!templates.has(name)) templates.set(name, fs.readFileSync(path.join(__dirname, 'templates', `${name}.html`), 'utf8'));
  return templates.get(name);
};

const ESC = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' };
const esc = (v) => String(v ?? '').replace(/[&<>"']/g, (c) => ESC[c]);
// {{key}} is escaped text; {{{key}}} is HTML built by this file from escaped parts.
const fill = (tpl, data) => tpl.replace(/\{\{\{(\w+)\}\}\}|\{\{(\w+)\}\}/g, (_, raw, key) => (raw ? String(data[raw] ?? '') : esc(data[key])));

const inr = (paise) => new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR' }).format((paise || 0) / 100);
const toDate = (v) => (v?.toDate ? v.toDate() : v instanceof Date ? v : v ? new Date(v) : null);
const istDateTime = (v) => (toDate(v) ? toDate(v).toLocaleString('en-IN', { timeZone: 'Asia/Kolkata', dateStyle: 'medium', timeStyle: 'short' }) : '—');
// Signing time to the second: it is printed beside the customer's signature and a letter without it is void.
const istDateTimeSec = (v) => toDate(v).toLocaleString('en-IN', { timeZone: 'Asia/Kolkata', day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit', second: '2-digit', hour12: true }).toUpperCase() + ' IST';
const istDmy = (v) => toDate(v).toLocaleDateString('en-GB', { timeZone: 'Asia/Kolkata', day: '2-digit', month: '2-digit', year: 'numeric' }); // DD/MM/YYYY
const istDay = (v) => (toDate(v) ? toDate(v).toLocaleDateString('en-IN', { timeZone: 'Asia/Kolkata', dateStyle: 'medium' }) : '—');
const dueDay = (ymd) => (ymd ? istDay(new Date(`${ymd}T00:00:00+05:30`)) : '—');
const rows = (pairs) => pairs.map(([a, b]) => `<tr><td>${esc(a)}</td><td class="num">${esc(b)}</td></tr>`).join('');
const fullName = (u) => `${u?.firstName || ''} ${u?.lastName || ''}`.trim() || 'Borrower';
const bankLine = (b) => (b ? `${b.holderName} · ${b.ifsc} · ${b.accountMasked}` : '—');
const CHANNELS = { online: 'Online payment (Razorpay)', cash: 'Cash', bank_transfer: 'Bank transfer', upi: 'UPI', cash_deposit: 'Cash deposit at bank' };

const get = async (p) => (await db().doc(p).get()).data();

// The values printed on each type of document.
const FIELDS = {
  async agreement(d) {
    const a = await get(`loan_agreements/${d.loanId}`);
    const k = a.kfs;
    return {
      borrower: k.borrower.name, product: k.product.title, signedAt: istDateTime(a.signedAt),
      principal: inr(k.quote.principalPaise), tenure: `${k.terms.tenureMonths} months, ${k.terms.frequency}`,
      rate: `${k.terms.flatRateBps / 100}% flat`, interest: inr(k.quote.interestPaise), totalPayable: inr(k.quote.totalPayablePaise),
      charges: inr(k.quote.chargesPaise), netDisbursal: inr(k.quote.netDisbursalPaise), apr: `${k.quote.aprPercent}%`,
      firstDueRule: k.repayment.firstDueRule,
      charges_: (k.quote.charges || []).map((c) => [c.label, inr(c.amountPaise)]),
      instalments_: k.quote.instalments.map((p, i) => [`${i + 1}`, inr(p)]),
      nominee: `${k.nominee.name} (${k.nominee.relationship}) · ${k.nominee.phoneMasked ?? '—'}`,
      referral: k.referral?.phoneMasked ?? 'None', bank: bankLine(k.bank), kfsHash: a.kfsHash,
    };
  },
  async disbursement_certificate(d) {
    const [loan, first] = await Promise.all([get(`loans/${d.loanId}`), get(`loan_schedules/${d.loanId}/installments/1`)]);
    const user = await get(`users/${loan.uid}`);
    return {
      borrower: fullName(user), product: loan.product.title, principal: inr(loan.quote.principalPaise), charges: inr(loan.quote.chargesPaise),
      amount: inr(loan.disbursement.amountPaise), disbursedAt: istDateTime(loan.disbursement.disbursedAt), utr: loan.disbursement.utr,
      bank: bankLine(loan.bank), totalPayable: inr(loan.quote.totalPayablePaise), instalmentCount: String(loan.quote.instalments.length),
      firstDue: dueDay(first?.dueDate),
    };
  },
  async receipt(d) {
    const [pay, loan] = await Promise.all([get(`loan_payments/${d.paymentId}`), get(`loans/${d.loanId}`)]);
    const user = await get(`users/${loan.uid}`);
    const cf = pay.carriedForward;
    return {
      borrower: fullName(user), amount: inr(pay.amountPaise), paidAt: istDateTime(pay.createdAt), channel: CHANNELS[pay.channel] || pay.channel,
      receiptNo: pay.receiptNo, reference: pay.channel === 'cash' ? 'Collected in person' : pay.reference,
      allocations_: pay.allocations.map((x) => [`Instalment ${x.n}`, inr(x.amountPaise)]),
      carry: cf ? `${inr(cf.amountPaise)} of instalment ${cf.fromN} was moved to instalment ${cf.toN}, as agreed at collection.` : '',
    };
  },
  async closure_certificate(d) {
    const loan = await get(`loans/${d.loanId}`);
    const [user, pays] = await Promise.all([
      get(`users/${loan.uid}`),
      db().collection('loan_payments').where('loanId', '==', d.loanId).where('status', '==', 'completed').get(),
    ]);
    return {
      borrower: fullName(user), product: loan.product.title, principal: inr(loan.quote.principalPaise),
      disbursedAt: istDay(loan.disbursement?.disbursedAt), totalPaid: inr(loan.summary.paidPaise), paymentCount: String(pays.size),
      closedAt: istDateTime(loan.closedAt),
    };
  },
};

FIELDS.emi_invoice = FIELDS.receipt; // same content, new name

// Disbursement invoice: short, like the EMI invoice: what was paid out, when, where to, and what was deducted.
FIELDS.disbursement_invoice = async (d) => {
  const [base, loan] = await Promise.all([FIELDS.disbursement_certificate(d), get(`loans/${d.loanId}`)]);
  return { ...base, charges_: (loan.quote.charges || []).map((c) => [c.label, inr(c.amountPaise)]) };
};

// Sanction letter: the signed KFS + letter, block for block as the customer read it before signing (sanction.js), with
// the company's digital signature and the borrower's KYC signature side by side. Both pictures' hash fragments are
// printed data, so swapping either picture changes the content hash. No borrower signature → the letter is not issued
// (the worker retries, then alerts admins).
FIELDS.sanction_letter = async (d) => {
  const [a, sig] = await Promise.all([get(`loan_agreements/${d.loanId}`), customerSignature(d.loanId)]);
  if (!toDate(a?.signedAt)) throw new Error(`sanction letter for ${d.loanId} is not signed`);
  return {
    blocks: sanctionBlocks(a.kfs, { signedAt: toDate(a.signedAt) }), coSigRef: companySignature().sha256.slice(0, 12).toUpperCase(),
    custSigSrc: sig.src, custSigRef: sig.sha256.slice(0, 12).toUpperCase(),
  };
};

// Sanction blocks → HTML. Every value is escaped; a table row's cells span the table's grid like the template.
const cellHtml = (c) => `<td${c.span > 1 ? ` colspan="${c.span}"` : ''}${c.b ? ' class="b"' : ''}>${esc(c.x).replace(/\n/g, '<br>')}</td>`;
const BLOCK_HTML = {
  title: (b) => `<h1 class="sl-title">${esc(b.x)}</h1>`,
  subtitle: (b) => `<h3 class="sl-sub">${esc(b.x)}</h3>`,
  p: (b) => `<p class="${[b.b && 'b', b.i && 'i', b.right && 'r'].filter(Boolean).join(' ')}">${esc(b.x)}</p>`,
  table: (b) => `<table class="sl"><colgroup>${'<col>'.repeat(b.cols)}</colgroup>${b.rows.map((r) => `<tr>${r.map(cellHtml).join('')}</tr>`).join('')}</table>`,
  accept: (b) => `<div class="sl-accept"><span class="tick">&#10003;</span> <b>${esc(b.x)}</b>${b.evidence ? `<div class="ev">${esc(b.evidence)}</div>` : ''}</div>`,
  stamp: (b, f) => {
    const col = (img, lines) => `<div class="col">${img}${(lines || []).map((l) => `<p class="${l.b ? 'b' : ''}">${esc(l.x)}</p>`).join('')}</div>`;
    const custImg = f.custSigSrc ? `<img class="sl-stamp" alt="Borrower signature" src="${f.custSigSrc}">` : '<div class="sl-stamp"></div>';
    return `<div class="sl-sign">${col(`<img class="sl-stamp" alt="Company signature" src="${companySignature().src}">`, b.left)}${col(custImg, b.right)}</div>`;
  },
  break: () => '<div class="sl-break"></div>',
};
const blocksHtml = (blocks, f = {}) => blocks.map((b) => BLOCK_HTML[b.t](b, f)).join('\n');

// The customer's signature picture from KYC (the latest one still in use). A missing or non-image file fails the
// document (the worker retries, then alerts admins): a disbursement letter is never issued without it.
async function customerSignature(loanId) {
  const { sniff } = require('../loans/kyc.service'); // lazy: these modules load the Firestore layer
  const { getFileStore } = require('../loans/filestore');
  const config = require('../config');
  const recs = (await db().collection('loan_documents').where('loanId', '==', loanId).orderBy('createdAt', 'asc').get()).docs.map((s) => s.data());
  const rec = recs.filter((r) => r.kind === 'signature' && ['submitted', 'accepted'].includes(r.state)).at(-1);
  if (!rec) throw new Error(`customer signature missing for ${loanId}`);
  const buf = await getFileStore().read(rec.fileRef, config.policy.maxUploadBytes);
  const mime = buf && sniff(buf);
  if (!mime || !mime.startsWith('image/')) throw new Error(`customer signature for ${loanId} is not readable as an image`);
  return { src: `data:${mime};base64,${buf.toString('base64')}`, sha256: sha256(buf) };
}

// Same content as the disbursement certificate, plus the signature page: the company's signature, the customer's
// signature and name, and the e-sign time to the second. The picture hashes are printed data, so they are covered by
// contentHash and the HMAC: swapping either picture changes the fingerprint.
FIELDS.disbursement_letter = async (d) => {
  const [base, agreement, sig] = await Promise.all([FIELDS.disbursement_certificate(d), get(`loan_agreements/${d.loanId}`), customerSignature(d.loanId)]);
  if (!toDate(agreement?.signedAt)) throw new Error(`e-sign time missing for ${d.loanId}`);
  const company = companySignature();
  return {
    ...base, custSigSrc: sig.src, custSigRef: sig.sha256.slice(0, 12).toUpperCase(), custSignedAt: istDateTimeSec(agreement.signedAt),
    coSigSrc: company.src, coSigRef: company.sha256.slice(0, 12).toUpperCase(),
  };
};

// NOC reference SMP/NOC/<year>/<4 digits>, numbered once per document: the counter and the document record change in one
// transaction and the number stays on the record, so a retried render reuses it and no number is skipped or repeated.
async function nocReference(d, year) {
  return db().runTransaction(async (tx) => {
    const ref = db().doc(`documents/${d.docId}`);
    const counter = db().doc(`counters/noc_${year}`);
    const [snap, cSnap] = await Promise.all([tx.get(ref), tx.get(counter)]);
    if (snap.data()?.nocRef) return snap.data().nocRef;
    const n = (cSnap.data()?.n || 0) + 1;
    const nocRef = `SMP/NOC/${year}/${String(n).padStart(4, '0')}`;
    tx.set(counter, { n });
    tx.update(ref, { nocRef });
    return nocRef;
  });
}

// No Objection Certificate (replaces the closure certificate). Loan agreement no. = the serial of the loan's signed
// agreement document; loan account no. = the loan number; customer ID = the customer's SMC… id.
FIELDS.noc = async (d) => {
  const loan = await get(`loans/${d.loanId}`);
  const [user, docs] = await Promise.all([get(`users/${loan.uid}`), db().collection('documents').where('loanId', '==', d.loanId).orderBy('createdAt', 'asc').get()]);
  const agreement = docs.docs.map((s) => s.data()).find((x) => ['agreement', 'sanction_letter'].includes(x.type));
  if (!agreement) throw new Error(`no loan agreement document for ${d.loanId}`);
  const issued = toDate(d.createdAt);
  const year = issued.toLocaleDateString('en-CA', { timeZone: 'Asia/Kolkata' }).slice(0, 4);
  return {
    date: istDmy(issued), nocRef: await nocReference(d, year), loanAccountNo: loan.loanId, customerId: loan.uid, borrower: fullName(user),
    agreementNo: agreement.serial, loanType: loan.product.title.toUpperCase(), closedOn: istDmy(loan.closedAt ?? issued),
  };
};

// What is printed (and hashed): identity + the type's fields.
async function loadFields(doc) {
  const fields = await FIELDS[doc.type](doc);
  return { type: doc.type, templateVersion: doc.templateVersion, serial: doc.serial, loanId: doc.loanId, generatedAt: istDateTime(doc.createdAt), fields };
}

async function compose(doc, printed) {
  const t = TYPES[doc.type];
  const f = printed.fields;
  const body = fill(template(`${doc.type}.${doc.templateVersion}`), {
    ...f, loanId: doc.loanId,
    companyName: COMPANY.legalName, companyAddress: COMPANY.registeredOffice, companyPhone: COMPANY.phone, companyWebsite: COMPANY.website, companyCin: COMPANY.cin,
    chargesTable: f.charges_?.length ? `<table><tr><th>Charge</th><th class="num">Amount</th></tr>${rows(f.charges_)}</table>` : '',
    instalmentRows: f.instalments_ ? rows(f.instalments_) : '',
    allocationRows: f.allocations_ ? rows(f.allocations_) : '',
    sanctionHtml: f.blocks ? blocksHtml(f.blocks, f) : '',
    carryNote: f.carry ? `<p class="note">${esc(f.carry)}</p>` : '',
  });
  const hash = contentHash(printed);
  // No QR code, verification link or fingerprint is printed (owner's decision): the content hash, PDF hash and HMAC stay
  // on the server and its verify endpoint.
  const html = fill(template(`layout.${doc.templateVersion}`), {
    title: t.title, serial: doc.serial, loanId: doc.loanId, generatedAt: printed.generatedAt, body,
    // footprint (layout v2): company letterhead and background mark; the corner logo and micro-text are in the footer
    markName: COMPANY.markName, companyName: COMPANY.legalName, companyAddress: COMPANY.registeredOffice,
    companyPhone: COMPANY.phone, companyWebsite: COMPANY.website, companyCin: COMPANY.cin, logoSrc: logoDataUri(),
  });
  const small = 'box-sizing:border-box;font-size:8px;color:#7b8794;width:100%;padding:0 14mm;font-family:Segoe UI,Arial,sans-serif;';
  const headerHtml = `<div style="${small}display:flex;justify-content:space-between;"><span>${esc(COMPANY.markName)} · ${esc(t.title)}</span><span>${esc(doc.serial)}</span></div>`;
  // Footer (bottom margin of every page): a line of micro-text with the company name and document number, the loan and
  // page number, and the faint corner logo. Kept out of the page body so it never overlaps content.
  const microText = Array(4).fill(`${COMPANY.markName.toUpperCase()} · ${doc.serial}`).join('   ·   ');
  const footerHtml = `<div style="${small}display:flex;align-items:flex-end;gap:6mm;">`
    + `<div style="flex:1;min-width:0;"><div style="font-size:5.5px;letter-spacing:0.4px;white-space:nowrap;overflow:hidden;margin-bottom:2px;">${esc(microText)}</div>`
    + `<div style="display:flex;justify-content:space-between;"><span>Loan ${esc(doc.loanId)}</span><span>Page <span class="pageNumber"></span> of <span class="totalPages"></span></span></div></div>`
    + `<img alt="" src="${logoDataUri()}" style="width:12mm;height:12mm;object-fit:contain;opacity:0.22;"></div>`;
  return { html, headerHtml, footerHtml, contentHash: hash };
}

module.exports = { TYPES, loadFields, compose, fill, esc, inr };
