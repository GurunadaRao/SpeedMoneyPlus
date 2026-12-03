// Phase 3 M3/M4 units: templates, hashing, signatures, and one real PDF render with headless Chrome.
const test = require('node:test');
const assert = require('node:assert');
const { fill, compose, inr } = require('../src/documents/compose');
const { contentHash, sign, signatureValid, newVerifyId, VERIFY_ID, sha256 } = require('../src/documents/signing');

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
test('real render: headless Chrome turns the layout into a PDF with the QR and fingerprint', { skip: !!process.env.FIRESTORE_EMULATOR_HOST && 'runs in npm test' }, async (t) => {
  let renderer;
  try {
    renderer = require('../src/documents/renderer').getRenderer();
    await require('puppeteer').launch({ headless: true, args: ['--no-sandbox'] }).then((b) => b.close());
  } catch (e) {
    t.skip(`no Chrome available: ${e.message}`);
    return;
  }
  const doc = { docId: 'gen_x', type: 'receipt', templateVersion: 'v1', serial: 'SM-ABCDEF12-001', loanId: 'ln_0123456789abcdef01234567', verifyId: newVerifyId() };
  const printed = {
    type: 'receipt', templateVersion: 'v1', serial: doc.serial, loanId: doc.loanId, generatedAt: '2 Dec 2026, 10:00 am',
    fields: { borrower: 'Priya <b>Sharma</b>', amount: '₹2,166.67', paidAt: '2 Dec 2026, 10:00 am', channel: 'Cash', receiptNo: 'RCPT-1', reference: 'Collected in person',
      allocations_: [['Instalment 1', '₹2,166.67']], carry: '' },
  };
  const c = await compose(doc, printed);
  assert.ok(c.html.includes('Priya &lt;b&gt;Sharma&lt;/b&gt;'), 'names are escaped');
  assert.ok(c.html.includes(c.contentHash) && c.html.includes(`/r/${doc.verifyId}`) && c.html.includes('<svg'), 'fingerprint, link and QR printed');
  const pdf = await renderer.renderPdf(c);
  await renderer.close();
  assert.equal(pdf.subarray(0, 5).toString(), '%PDF-');
  assert.ok(pdf.length > 5000, `a real document (${pdf.length} bytes)`);
  assert.match(sha256(pdf), /^[a-f0-9]{64}$/);
  assert.equal((await compose(doc, printed)).contentHash, c.contentHash, 'rendering again prints the same fingerprint');
});
