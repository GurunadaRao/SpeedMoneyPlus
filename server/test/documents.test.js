// Phase 3 M3/M4 units: templates, hashing, signatures, and one real PDF render with headless Chrome.
const test = require('node:test');
const assert = require('node:assert');
const { fill, compose, inr } = require('../src/documents/compose');
const { contentHash, sign, signatureValid, newVerifyId, VERIFY_ID, sha256 } = require('../src/documents/signing');

test('file names are <id>_<type>.pdf: loan number for loan documents, receipt number for receipts', () => {
  const { fileName } = require('../src/documents/document.service');
  const loanId = 'SMLK7Q2M9X4P';
  assert.equal(fileName({ type: 'sanction_letter', loanId }), 'SMLK7Q2M9X4P_sanction-letter.pdf');
  assert.equal(fileName({ type: 'disbursement_invoice', loanId }), 'SMLK7Q2M9X4P_disbursement-invoice.pdf');
  assert.equal(fileName({ type: 'agreement', loanId }), 'SMLK7Q2M9X4P_e-sign.pdf', 'signed before the sanction letter: name kept');
  assert.equal(fileName({ type: 'disbursement_certificate', loanId }), 'SMLK7Q2M9X4P_disbursement.pdf');
  assert.equal(fileName({ type: 'noc', loanId }), 'SMLK7Q2M9X4P_noc.pdf');
  assert.equal(fileName({ type: 'closure_certificate', loanId }), 'SMLK7Q2M9X4P_closure.pdf', 'documents issued before the rename keep their name');
  assert.equal(fileName({ type: 'emi_invoice', loanId, receiptNo: 'RC7Q2M9X4PK3HV8' }), 'RC7Q2M9X4PK3HV8_emi-invoice.pdf');
  assert.equal(fileName({ type: 'disbursement_letter', loanId }), 'SMLK7Q2M9X4P_disbursement.pdf');
  assert.equal(fileName({ type: 'receipt', loanId, receiptNo: 'RC7Q2M9X4PK3HV8' }), 'RC7Q2M9X4PK3HV8_emi.pdf', 'documents issued before the rename keep their name');
  assert.equal(fileName({ type: 'emi_invoice', loanId, serial: 'SM-ABCD1234-003' }), 'SM-ABCD1234-003_emi-invoice.pdf', 'older invoices: serial');
});

test('ids people read stay within their limits: loan 12, customer 12, receipt 15', () => {
  const { newLoanId, newCustomerId, newReceiptNo, ID } = require('../src/loans/common');
  for (let i = 0; i < 200; i += 1) {
    assert.match(newLoanId(), /^SML[0-9A-HJKMNP-TV-Z]{9}$/);
    assert.match(newCustomerId(), /^SMC[0-9A-HJKMNP-TV-Z]{9}$/);
    assert.match(newReceiptNo(), /^RC[0-9A-HJKMNP-TV-Z]{13}$/);
  }
  assert.ok(ID('ln').test(newLoanId()) && ID('ln').test(`ln_${'a'.repeat(24)}`), 'new and older loan ids both accepted');
  assert.ok(!ID('ln').test('SMLK7Q2M9X4') && !ID('ln').test('smlk7q2m9x4p') && !ID('ln').test('SMLK7Q2M9X4PZ'));
});

test('every document type carries the company footprint: letterhead, background name, corner logo, micro-text', async () => {
  const { TYPES } = require('../src/documents/compose');
  const { COMPANY } = require('../src/documents/company');
  for (const type of Object.keys(TYPES)) {
    const doc = { docId: 'gen_0123456789abcdef01234567', type, templateVersion: TYPES[type].version, serial: 'SM-ABCD1234-001', loanId: 'SMLK7Q2M9X4P', verifyId: newVerifyId() };
    const printed = { type, templateVersion: doc.templateVersion, serial: doc.serial, loanId: doc.loanId, generatedAt: '2 Dec 2026', fields: {} };
    const { html, footerHtml, contentHash: hash } = await compose(doc, printed);
    assert.equal(TYPES[type].version, 'v2');
    for (const s of [COMPANY.legalName, COMPANY.cin, COMPANY.registeredOffice, COMPANY.phone, COMPANY.website]) assert.ok(html.includes(s), `${type}: letterhead has ${s}`);
    assert.ok(html.includes(`<span>${COMPANY.markName}</span>`), `${type}: background name`);
    assert.equal((html.match(/src="data:image\/jpeg;base64,/g) || []).length, 1, `${type}: letterhead logo in the page`);
    assert.equal((footerHtml.match(/src="data:image\/jpeg;base64,/g) || []).length, 1, `${type}: corner logo in the footer margin (never over content)`);
    assert.ok(footerHtml.includes(`${COMPANY.markName.toUpperCase()} · ${doc.serial}`), `${type}: micro-text with the company name and document number`);
    assert.ok(!footerHtml.includes(hash.slice(0, 16)), `${type}: no fingerprint in the footer`);
    assert.ok(!html.includes(hash) && !html.includes(hash.slice(0, 16)) && !html.includes(doc.verifyId) && !html.includes('<svg'), `${type}: no QR code, fingerprint or verify id printed`);
    assert.ok(!html.includes('{{'), `${type}: no unfilled placeholder`);
  }
});

test('the company signature picture is the approved one (changing it is a deliberate change)', () => {
  const { companySignature } = require('../src/documents/company');
  assert.equal(companySignature().sha256, 'dbffd98f118115cdc137c49acc45759b9ab5814763467d08cf78e310b0bdafde');
  assert.match(companySignature().src, /^data:image\/png;base64,/);
});

test('documents issued before the rename cannot be queued again', () => {
  assert.throws(() => require('../src/documents/document.service').enqueue({}, { loanId: 'SMLK7Q2M9X4P', uid: 'u' }, [{ type: 'closure_certificate' }]), /unknown document type/);
  const { TYPES } = require('../src/documents/compose');
  const { enqueue } = require('../src/documents/document.service');
  assert.deepEqual(Object.keys(TYPES).filter((k) => TYPES[k].legacy).sort(), ['agreement', 'closure_certificate', 'disbursement_certificate', 'disbursement_letter', 'receipt']);
  assert.throws(() => enqueue({}, { loanId: 'SMLK7Q2M9X4P', uid: 'u' }, [{ type: 'agreement' }]), /unknown document type/, 'e-sign now issues the sanction letter');
  assert.throws(() => enqueue({}, { loanId: 'SMLK7Q2M9X4P', uid: 'u' }, [{ type: 'disbursement_letter' }]), /unknown document type/, 'payout now issues the disbursement invoice');
  assert.throws(() => enqueue({}, { loanId: 'SMLK7Q2M9X4P', uid: 'u' }, [{ type: 'receipt' }]), /unknown document type/);
  assert.throws(() => enqueue({}, { loanId: 'SMLK7Q2M9X4P', uid: 'u' }, [{ type: 'disbursement_certificate' }]), /unknown document type/);
});

test('templates escape every value; only server-built HTML is raw', () => {
  const out = fill('<p>{{name}}</p>{{{rows}}}', { name: '<script>alert(1)</script> & "x"', rows: '<tr><td>1</td></tr>' });
  assert.equal(out, '<p>&lt;script&gt;alert(1)&lt;/script&gt; &amp; &quot;x&quot;</p><tr><td>1</td></tr>');
  assert.equal(fill('{{missing}}|{{{gone}}}', {}), '|');
  assert.equal(inr(21666667), '₹2,16,666.67'); // Indian grouping
});

test('content hash: same printed data → same hash, whatever the key order; any change → new hash', () => {
  const a = { type: 'receipt', serial: 'SM-1-001', fields: { amount: '₹10.00', paidAt: '1 Dec 2026' } };
  const b = { fields: { paidAt: '1 Dec 2026', amount: '₹10.00' }, serial: 'SM-1-001', type: 'receipt' };
  assert.equal(contentHash(a), contentHash(b));
  assert.notEqual(contentHash(a), contentHash({ ...a, fields: { ...a.fields, amount: '₹10.01' } }));
});

test('signature: valid for the record as issued; any edited field, or another key, fails', () => {
  const rec = { docId: 'gen_1', verifyId: newVerifyId(), type: 'receipt', loanId: 'ln_1', serial: 'SM-1-001', contentHash: 'a'.repeat(64), sha256: 'b'.repeat(64) };
  rec.signature = sign(rec);
  assert.ok(signatureValid(rec));
  for (const k of ['docId', 'verifyId', 'type', 'loanId', 'serial', 'contentHash', 'sha256']) {
    assert.equal(signatureValid({ ...rec, [k]: `${rec[k]}x` }), false, `${k} edited`);
  }
  assert.equal(signatureValid(rec, 'another-secret-of-sufficient-length-000'), false);
  for (const bad of [undefined, '', 'zz', 'a'.repeat(63)]) assert.equal(signatureValid({ ...rec, signature: bad }), false);
  assert.match(newVerifyId(), VERIFY_ID);
  assert.notEqual(newVerifyId(), newVerifyId());
});

// Runs in `npm test`. Skipped in the emulator suites: Chrome competes for CPU with the emulator and slows every
// other test file running in parallel.
test('real render: headless Chrome turns the layout into a PDF with no QR code or fingerprint', { skip: !!process.env.FIRESTORE_EMULATOR_HOST && 'runs in npm test' }, async (t) => {
  let renderer;
  try {
    renderer = require('../src/documents/renderer').getRenderer();
    await require('puppeteer').launch({ headless: true, args: ['--no-sandbox'] }).then((b) => b.close());
  } catch (e) {
    t.skip(`no Chrome available: ${e.message}`);
    return;
  }
  const doc = { docId: 'gen_x', type: 'emi_invoice', templateVersion: 'v2', serial: 'SM-ABCDEF12-001', loanId: 'ln_0123456789abcdef01234567', verifyId: newVerifyId() };
  const printed = {
    type: 'emi_invoice', templateVersion: 'v2', serial: doc.serial, loanId: doc.loanId, generatedAt: '2 Dec 2026, 10:00 am',
    fields: { borrower: 'Priya <b>Sharma</b>', amount: '₹2,166.67', paidAt: '2 Dec 2026, 10:00 am', channel: 'Cash', receiptNo: 'RCPT-1', reference: 'Collected in person',
      allocations_: [['Instalment 1', '₹2,166.67']], carry: '' },
  };
  const c = await compose(doc, printed);
  assert.ok(c.html.includes('Priya &lt;b&gt;Sharma&lt;/b&gt;'), 'names are escaped');
  assert.ok(!c.html.includes(c.contentHash), 'fingerprint not printed (kept on the server)');
  assert.ok(!c.html.includes('<svg') && !c.html.includes(`/r/${doc.verifyId}`) && !/genuine|scan the code|verification page/i.test(c.html), 'no QR code, link or verify text');
  const pdf = await renderer.renderPdf(c);
  await renderer.close();
  assert.equal(pdf.subarray(0, 5).toString(), '%PDF-');
  assert.ok(pdf.length > 5000, `a real document (${pdf.length} bytes)`);
  assert.match(sha256(pdf), /^[a-f0-9]{64}$/);
  assert.equal((await compose(doc, printed)).contentHash, c.contentHash, 'rendering again prints the same fingerprint');
});

// ── sanction letter (KFS + letter, docs/templates-source/SANCTION.pdf) ──
const { sanctionBlocks, inWords, runs } = require('../src/documents/sanction');
const { quote } = require('../src/finance/pricing');
const sampleKfs = (over = {}) => {
  const q = quote({ principalPaise: 4_500_000, flatRateBps: 2700, tenureMonths: 2, charges: [{ code: 'platform_charge', type: 'fixed', value: 50_000 }] });
  return {
    loanId: 'SMLK7Q2M9X4P', product: { title: 'Personal Loan' }, borrower: { name: 'Asha <Rao>' },
    terms: { principalPaise: 4_500_000, tenureMonths: 2, flatRateBps: 2700, frequency: 'monthly' },
    quote: { ...q, charges: q.charges.map((c) => ({ ...c, label: 'Platform charge' })) },
    repayment: { emiPlan: { start: 'next_month', days: [5] } }, sanctionedOn: '2026-12-03',
    policy: { lateFee: { enabled: true, graceDays: 5, feePaise: 25_000 }, foreclosure: { enabled: true, feeBps: 0, rebateBps: 5000, minPaidInstalments: 1 }, coolingOff: { enabled: true, days: 1 }, bounceFeePaise: 0 },
    officer: null, ...over,
  };
};
const text = (blocks) => JSON.stringify(blocks);

test("sanction letter: every template section, in order, with the loan's real values", () => {
  const b = sanctionBlocks(sampleKfs(), { asOf: new Date('2026-12-04T06:00:00Z') });
  const order = ['Key Facts Statement', 'Part 1 (Interest rate and fees/charges)', 'Part 2 (Other qualitative information)', 'Detailed Repayment/Account Statement Schedule', 'COMPUTATION OF APR', 'SANCTION LETTER'];
  const at = order.map((s) => text(b).indexOf(s));
  assert.ok(at.every((i, k) => i > 0 && (k === 0 || i > at[k - 1])), `sections in template order: ${at}`);
  for (const s of ['Loan Sanction date- 03-12-2026', 'SMLK7Q2M9X4P', '₹45,000', '100% Upfront', '2 months', '₹28,575 (EMI 1–2)', '32 days', '27% Fixed',
    '₹500 Platform charge (Upfront)', '₹250 per overdue instalment', '50% of the future interest is waived', '1 day', 'Sayyam Investments Private Limited',
    'Katikala Suresh', 'support@speedmoneyplus.com', 'INR FORTY-FIVE THOUSAND ONLY', 'INR TWENTY-EIGHT THOUSAND FIVE HUNDRED AND SEVENTY-FIVE ONLY',
    '05/01/2027', '05/02/2027', 'Designation: Director', '7 (seven) working days', 'Non-Performing Asset (NPA)']) assert.ok(text(b).includes(s), `prints ${s}`);
  for (const t of b.filter((x) => x.t === 'table')) for (const r of t.rows) assert.equal(r.reduce((s, c) => s + c.span, 0), t.cols, 'each row fills the grid');
  assert.deepEqual(b.filter((x) => x.t === 'accept').map((x) => x.evidence), [null, null], 'not signed yet: no OTP evidence');
});

test('sanction letter: once signed, the dates and acceptance come from the OTP signing time; staff grievance officer wins', () => {
  const kfs = sampleKfs({ officer: { name: 'Meera Iyer', email: 'grievance@speedmoneyplus.in', phone: '9000000001', address: 'Office, Vijayawada 520001', hours: null } });
  const b = sanctionBlocks(kfs, { signedAt: new Date('2026-12-10T05:30:15Z'), asOf: new Date('2030-01-01') });
  assert.match(b.find((x) => x.t === 'accept').evidence, /^Accepted electronically with OTP on 10 DEC 2026, 11:00:15 AM IST$/);
  assert.ok(text(b).includes('10/12/2026 (100% upfront, after e-sign)'), 'disbursement date expected from the signing day, not today');
  assert.ok(text(b).includes('Meera Iyer') && text(b).includes('Designation: Redressal Officer') && !text(b).includes('support@speedmoneyplus.com'));
  assert.equal(text(sanctionBlocks(kfs, { signedAt: new Date('2026-12-10T05:30:15Z') })), text(b), 'the signed letter never changes with time');
});

test('sanction letter: amounts in words (Indian system) and EMI runs', () => {
  assert.equal(inWords(4_500_000), 'INR FORTY-FIVE THOUSAND ONLY');
  assert.equal(inWords(5_471_100), 'INR FIFTY-FOUR THOUSAND SEVEN HUNDRED AND ELEVEN ONLY');
  assert.equal(inWords(1_250_000_050), 'INR ONE CRORE TWENTY-FIVE LAKH AND FIFTY PAISE ONLY');
  assert.deepEqual(runs([3, 3, 2]).map((r) => r.label), ['EMI 1–2', 'EMI 3']);
  const b = sanctionBlocks(sampleKfs({ quote: { ...sampleKfs().quote, instalments: [2_275_900, 2_275_800] } }));
  assert.ok(text(b).includes('(EMI 1); INR'), 'unequal EMIs are listed one by one');
});

test('sanction letter PDF body: escaped values, template grid, company stamp, no fingerprint', async () => {
  const blocks = sanctionBlocks(sampleKfs(), { signedAt: new Date('2026-12-10T05:30:15Z') });
  const doc = { docId: 'gen_s', type: 'sanction_letter', templateVersion: 'v2', serial: 'SM-ABCD1234-001', loanId: 'SMLK7Q2M9X4P', verifyId: newVerifyId() };
  const custSigSrc = 'data:image/png;base64,Qk9SUk9XRVI=';
  const c = await compose(doc, { type: doc.type, templateVersion: 'v2', serial: doc.serial, loanId: doc.loanId, generatedAt: '10 Dec 2026', fields: { blocks, coSigRef: 'ABC', custSigSrc, custSigRef: 'DEF' } });
  assert.ok(c.html.includes('Asha &lt;Rao&gt;') && !c.html.includes('Asha <Rao>'), 'names escaped');
  assert.ok(c.html.includes('<td colspan="2" class="b">Loan proposal/ account No.</td>'), 'template grid kept');
  // one signatures row: company digital signature (left) and the borrower's signature (right), each with its lines
  const row = c.html.slice(c.html.indexOf('<div class="sl-sign">'));
  const [left, right] = row.split('<div class="col">').slice(1);
  assert.ok(left.includes('alt="Company signature"') && left.includes('Name: Katikala Suresh') && left.includes('Designation: Director'));
  assert.ok(right.includes(`alt="Borrower signature" src="${custSigSrc}"`) && right.includes('Name: Asha &lt;Rao&gt;') && right.includes('Borrower')
    && right.includes('Signed on 10 DEC 2026, 11:00:15 AM IST'));
  assert.equal((c.html.match(/class="sl-break"/g) || []).length, 2, 'Part 2 and the letter start new pages');
  assert.ok(!c.html.includes(c.contentHash) && !c.html.includes('<svg'));
});
