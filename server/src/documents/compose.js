// Turns a queued document into printable HTML (Phase 3 M3.1/M3.2, M4.1). Pure apart from the Firestore reads in
// loadFields(): the printed values come only from stored records, and everything printed is covered by contentHash.
// Templates are versioned files: templates/{type}.{version}.html inside templates/layout.{version}.html.
const fs = require('node:fs');
const path = require('node:path');
const QRCode = require('qrcode');
const { db } = require('../config/firebase');
const { contentHash, verifyUrl } = require('./signing');

const TYPES = {
  agreement: { title: 'Loan Agreement', version: 'v1' },
  disbursement_certificate: { title: 'Disbursement Certificate', version: 'v1' },
  receipt: { title: 'Payment Receipt', version: 'v1' },
  closure_certificate: { title: 'Loan Closure Certificate', version: 'v1' },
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
    chargesTable: f.charges_?.length ? `<table><tr><th>Charge</th><th class="num">Amount</th></tr>${rows(f.charges_)}</table>` : '',
    instalmentRows: f.instalments_ ? rows(f.instalments_) : '',
    allocationRows: f.allocations_ ? rows(f.allocations_) : '',
    carryNote: f.carry ? `<p class="note">${esc(f.carry)}</p>` : '',
  });
  const url = verifyUrl(doc.verifyId);
  const hash = contentHash(printed);
  const qrSvg = await QRCode.toString(url, { type: 'svg', margin: 0, errorCorrectionLevel: 'M' });
  const html = fill(template(`layout.${doc.templateVersion}`), {
    title: t.title, serial: doc.serial, loanId: doc.loanId, generatedAt: printed.generatedAt,
    watermark: `${doc.loanId} · ${doc.serial} · ${printed.generatedAt}`, body, qrSvg, verifyUrl: url, contentHash: hash,
  });
  const small = 'font-size:8px;color:#7b8794;width:100%;padding:0 14mm;font-family:Segoe UI,Arial,sans-serif;';
  const headerHtml = `<div style="${small}display:flex;justify-content:space-between;"><span>SpeedMoney Plus · ${esc(t.title)}</span><span>${esc(doc.serial)}</span></div>`;
  const footerHtml = `<div style="${small}display:flex;justify-content:space-between;"><span>Loan ${esc(doc.loanId)} · fingerprint ${esc(hash.slice(0, 16))}…</span>`
    + '<span>Page <span class="pageNumber"></span> of <span class="totalPages"></span></span></div>';
  return { html, headerHtml, footerHtml, contentHash: hash };
}

module.exports = { TYPES, loadFields, compose, fill, esc, inr };
