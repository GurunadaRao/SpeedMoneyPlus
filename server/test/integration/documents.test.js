// Phase 3 M3/M4: generated documents end to end, with a stand-in renderer (the real Chrome render is in
// test/documents.test.js) and the in-memory store. Run via: npm run test:emu
const crypto = require('node:crypto');
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq } = require('../helpers/emu');
const L = require('../helpers/loans');

test('generated documents: queue, render, download, verify, revoke', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, db, base } = h;
  const A = await admin('admin', `doc-a-${uniq('x')}@loan-test.in`);
  const B = await admin('admin', `doc-b-${uniq('x')}@loan-test.in`);
  const sup = await admin('support');
  const product = await L.newProduct(h, A);

  const { setRenderer } = require('../../src/documents/renderer');
  const { setDocStore, MemoryDocStore } = require('../../src/documents/store');
  const { processOnce } = require('../../src/documents/worker');
  const store = new MemoryDocStore();
  setDocStore(store);
  const rendered = []; // the HTML each "render" received
  const fakeRenderer = { renderPdf: async ({ html }) => { rendered.push(html); return Buffer.from(`%PDF-1.7 fake ${crypto.createHash('sha256').update(html).digest('hex')}`); }, close: async () => {} };
  setRenderer(fakeRenderer);

  const docsOf = async (loanId) => (await db().collection('documents').where('loanId', '==', loanId).get()).docs.map((d) => d.data()).sort((a, b) => a.serial.localeCompare(b.serial));
  const list = (c, loanId) => api('GET', `/api/documents?loanId=${loanId}`, { token: c.token });
  const download = (c, docId) => api('GET', `/api/documents/${docId}/download`, { token: c.token });
  const verify = (id, q = '') => api('GET', `/api/verify/r/${id}${q}`);
  const pay = (loanId, amountPaise) => api('POST', `/api/admin/loans/${loanId}/payments`, { token: A.token, body: { amountPaise, channel: 'bank_transfer', reference: uniq('NEFT').toUpperCase().padEnd(12, 'X') } });
  async function activeLoan() {
    const c = await customer(uniq('dc'));
    const loanId = await L.activeLoan(h, { starter: A, confirmer: B, verifier: A }, c, product.productId);
    return { c, loanId };
  }

  await t.test('sanction letter + disbursement invoice are queued with the events, rendered by the worker, downloadable by the owner only', async () => {
    const { c, loanId } = await activeLoan();
    let docs = await docsOf(loanId);
    assert.deepEqual(docs.map((d) => [d.type, d.status]), [['sanction_letter', 'pending'], ['disbursement_invoice', 'pending']]);
    const short = loanId.slice(-8).toUpperCase();
    assert.deepEqual(docs.map((d) => d.serial), [`SM-${short}-001`, `SM-${short}-002`]);
    for (const d of docs) assert.match(d.verifyId, /^[A-Za-z0-9_-]{22}$/);

    const before = expect(await list(c, loanId), 200).documents;
    assert.deepEqual(before.map((d) => d.status), ['preparing', 'preparing']);
    assert.equal(before[0].verifyUrl, null, 'no link before the document exists');
    expect(await download(c, docs[0].docId), 409, 'DOCUMENT_NOT_READY');
    assert.deepEqual(expect(await verify(docs[0].verifyId), 200).status, 'pending');

    assert.equal(await processOnce({ loanId }), 2);
    docs = await docsOf(loanId);
    for (const d of docs) {
      assert.equal(d.status, 'active');
      assert.equal(d.sha256, crypto.createHash('sha256').update(store.get(d.storageId)).digest('hex'), 'the stored hash is the hash of the stored file');
      assert.match(d.signature, /^[a-f0-9]{64}$/);
    }
    const [agreementHtml, payoutHtml] = rendered.slice(-2);
    for (const s of [`SM-${short}-001`, loanId, 'Priya Sharma', 'Key Facts Statement', 'Part 2 (Other qualitative information)', 'COMPUTATION OF APR', 'SANCTION LETTER',
      'Sayyam Investments Private Limited', 'Designation: Director', 'alt="Company signature"', 'alt="Borrower signature" src="data:image/']) assert.ok(agreementHtml.includes(s), `sanction letter prints ${s}`);
    assert.match(agreementHtml, /Signed on \d{2} \w{3} \d{4}, \d{2}:\d{2}:\d{2} (AM|PM) IST/, 'borrower signature carries the OTP signing time');
    assert.equal((agreementHtml.match(/Accepted electronically with OTP on \d{2} \w{3} \d{4}, \d{2}:\d{2}:\d{2} (AM|PM) IST/g) || []).length, 2, 'OTP acceptance under the KFS and the letter');
    for (const d of docs) assert.ok(!rendered.slice(-2).some((x) => x.includes(d.contentHash) || x.includes(d.verifyId)), 'no fingerprint or verify id printed');
    L.assertNoLeak([agreementHtml, payoutHtml], [L.AADHAAR, L.PAN, L.BANK.accountNumber, '9876501234']);
    // the disbursement invoice is short, like an EMI invoice: no signature page
    for (const s of ['Disbursement Invoice', 'Amount paid out', 'Bank reference (UTR)', 'Priya Sharma', 'Charges deducted']) assert.ok(payoutHtml.includes(s), `invoice prints ${s}`);
    assert.ok(!payoutHtml.includes('<img src="data:image/png;base64,') && !payoutHtml.includes('Signed on'), 'no signature page');

    const listed = expect(await list(c, loanId), 200).documents;
    assert.deepEqual(listed.map((d) => [d.type, d.status]), [['sanction_letter', 'active'], ['disbursement_invoice', 'active']]);
    assert.deepEqual(Object.keys(listed[0]).sort(), ['docId', 'generatedAt', 'revokedAt', 'serial', 'status', 'title', 'type', 'verifyUrl']);
    const dl = expect(await download(c, docs[0].docId), 200);
    assert.match(dl.url, new RegExp(`^memory://${loanId}/${loanId}_sanction-letter_${docs[0].docId}\\.pdf\\?expires=\\d+$`));
    assert.ok(new Date(dl.expiresAt) - Date.now() <= 300_000, 'short-lived link');

    // With a public address the link goes through this server, which names the file <loan number>_<type>.pdf.
    const relay = require('express')().use('/files', require('../../src/files/links').router).listen(0);
    h.config.publicUrl = `http://127.0.0.1:${relay.address().port}`;
    try {
      for (const [d, name] of [[docs[0], `${loanId}_sanction-letter.pdf`], [docs[1], `${loanId}_disbursement-invoice.pdf`]]) {
        const named = expect(await download(c, d.docId), 200);
        assert.match(named.url, new RegExp(`/files/gdoc/${d.docId}\\?m=GET&exp=\\d+&sig=[a-f0-9]{64}$`));
        const r = await fetch(named.url, { headers: { Connection: 'close' } });
        assert.equal(r.status, 200);
        assert.equal(r.headers.get('content-disposition'), `attachment; filename="${name}"`);
        assert.equal(r.headers.get('content-type'), 'application/pdf');
        assert.deepEqual(Buffer.from(await r.arrayBuffer()), store.get(d.storageId));
        const forged = await fetch(named.url.replace(/sig=[a-f0-9]+/, `sig=${'0'.repeat(64)}`), { headers: { Connection: 'close' } });
        assert.equal(forged.status, 403);
      }
    } finally {
      h.config.publicUrl = null;
      relay.close();
    }

    const other = await customer(uniq('do'));
    expect(await download(other, docs[0].docId), 404, 'NOT_FOUND');
    expect(await list(other, loanId), 404, 'NOT_FOUND');
    expect(await download(c, 'gen_nope'), 404, 'NOT_FOUND');
    expect(await api('GET', `/api/documents?loanId=${loanId}`), 401);

    // staff: real states, audited download
    const staff = expect(await api('GET', `/api/admin/loans/${loanId}/generated-documents`, { token: sup.token }), 200).documents;
    assert.equal(staff[0].sha256, docs[0].sha256);
    expect(await api('GET', `/api/admin/generated-documents/${docs[1].docId}/download`, { token: sup.token }), 200);
    assert.equal((await db().collection('audit_events').where('type', '==', 'document_downloaded').where('meta.docId', '==', docs[1].docId).get()).size, 1);
    assert.equal(await processOnce({ loanId }), 0, 'nothing is rendered twice');
  });

  await t.test('verification: genuine, file match, no personal data; tampering and unknown ids are caught', async () => {
    const { loanId } = await activeLoan();
    await processOnce({ loanId });
    const [d] = await docsOf(loanId);
    const v = expect(await verify(d.verifyId), 200);
    assert.deepEqual(v, { valid: true, status: 'active', type: 'sanction_letter', title: 'Sanction Letter', serial: d.serial, issuedAt: v.issuedAt, revokedAt: null, sha256: d.sha256, contentHash: d.contentHash });
    assert.ok(!JSON.stringify(v).includes('Priya') && !JSON.stringify(v).includes(loanId), 'no name, no loan id');
    assert.equal(expect(await verify(d.verifyId, `?sha256=${d.sha256}`), 200).fileMatches, true);
    assert.equal(expect(await verify(d.verifyId, `?sha256=${'0'.repeat(64)}`), 200).fileMatches, false);
    expect(await verify(d.verifyId, '?sha256=nothex'), 400, 'VALIDATION_ERROR');

    const pageRes = await fetch(`${base}/r/${d.verifyId}`);
    const html = await pageRes.text();
    assert.equal(pageRes.status, 200);
    assert.ok(html.includes('Genuine document') && html.includes(d.serial) && html.includes(d.sha256));
    assert.ok(!html.includes('Priya') && !html.includes('<script'), 'no PII, no scripts');
    assert.equal(pageRes.headers.get('cache-control'), 'no-store');

    for (const id of [crypto.randomBytes(16).toString('base64url'), 'short', `${d.verifyId}x`]) expect(await verify(id), 404, 'NOT_FOUND');
    const missing = await fetch(`${base}/r/${crypto.randomBytes(16).toString('base64url')}`);
    assert.equal(missing.status, 404);
    assert.ok((await missing.text()).includes('Not found'));

    // someone edits the record in the database: the signature no longer matches
    await db().doc(`documents/${d.docId}`).update({ sha256: 'f'.repeat(64) });
    const forged = expect(await verify(d.verifyId), 200);
    assert.deepEqual([forged.valid, forged.status], [false, 'invalid']);
    assert.ok((await (await fetch(`${base}/r/${d.verifyId}`)).text()).includes('Cannot be verified'));
  });

  await t.test('receipts per payment; a reversal revokes the receipt (and the NOC if the loan reopens)', async () => {
    const { c, loanId } = await activeLoan();
    expect(await pay(loanId, 100_000), 201);
    let docs = await docsOf(loanId);
    const receipt = docs.find((d) => d.type === 'emi_invoice');
    assert.ok(receipt.serial.endsWith('-003'), 'the per-loan number keeps counting');
    assert.match(receipt.paymentId, /^pay_/);
    await processOnce({ loanId });
    assert.ok(rendered.at(-1).includes('EMI Invoice') && rendered.at(-1).includes('Invoice number') && rendered.at(-1).includes('Instalment 1'));

    expect(await api('POST', `/api/admin/payments/${receipt.paymentId}/reverse`, { token: A.token, body: { reason: 'Bounced bank transfer' } }), 200);
    const revoked = (await db().doc(`documents/${receipt.docId}`).get()).data();
    assert.deepEqual([revoked.status, revoked.revokedBy], ['revoked', A.adminId]);
    assert.match(revoked.revokeReason, /Bounced bank transfer/);
    const v = expect(await verify(receipt.verifyId), 200);
    assert.deepEqual([v.valid, v.status], [false, 'revoked']);
    assert.ok(v.revokedAt);
    expect(await download(c, receipt.docId), 410, 'DOCUMENT_REVOKED');
    expect(await api('GET', `/api/admin/generated-documents/${receipt.docId}/download`, { token: A.token }), 200); // kept for the record
    assert.equal(expect(await list(c, loanId), 200).documents.find((d) => d.docId === receipt.docId).status, 'revoked');

    // pay everything: invoice + NOC; reverse it: the loan reopens and both are revoked
    const left = (await db().doc(`loans/${loanId}`).get()).data().summary.outstandingPaise;
    expect(await pay(loanId, left), 201);
    docs = await docsOf(loanId);
    const closure = docs.find((d) => d.type === 'noc');
    const last = docs.filter((d) => d.type === 'emi_invoice').at(-1);
    await processOnce({ loanId });
    const nocHtml = rendered.slice(-2).find((x) => x.includes('No Objection Certificate'));
    assert.ok(nocHtml, 'the NOC was rendered');
    const closed = (await db().doc(`documents/${closure.docId}`).get()).data();
    assert.match(closed.nocRef, /^SMP\/NOC\/\d{4}\/\d{4}$/, 'numbered once, kept on the record');
    const agreementDoc = (await docsOf(loanId)).find((x) => x.type === 'sanction_letter');
    for (const s of [closed.nocRef, loanId, (await db().doc(`loans/${loanId}`).get()).data().uid, agreementDoc.serial, 'Priya Sharma', 'LOAN CLOSURE DATE:', 'To whomsoever it may concern', 'Authorized signatory', 'U70200AP2026PTC128551']) {
      assert.ok(nocHtml.includes(s), `NOC prints ${s}`);
    }
    assert.ok(!nocHtml.includes('system-generated receipt'));
    await processOnce({ loanId }); // a second pass renders nothing new: the number does not change
    assert.equal((await db().doc(`documents/${closure.docId}`).get()).data().nocRef, closed.nocRef);
    assert.equal((await db().doc(`documents/${closure.docId}`).get()).data().status, 'active');
    expect(await api('POST', `/api/admin/payments/${last.paymentId}/reverse`, { token: A.token, body: { reason: 'Cheque returned unpaid' } }), 200);
    assert.equal((await db().doc(`loans/${loanId}`).get()).data().status, 'ACTIVE');
    for (const d of [closure, last]) assert.equal((await db().doc(`documents/${d.docId}`).get()).data().status, 'revoked', d.type);
  });

  await t.test('no borrower signature: the sanction letter is never issued; the disbursement invoice (no signature) still is', async () => {
    const { loanId } = await activeLoan();
    const sigs = (await db().collection('loan_documents').where('loanId', '==', loanId).get()).docs.filter((s) => s.data().kind === 'signature');
    assert.ok(sigs.length);
    for (const s of sigs) await s.ref.update({ state: 'superseded' });
    await processOnce({ loanId });
    const docs = await docsOf(loanId);
    const letter = docs.find((d) => d.type === 'sanction_letter');
    assert.notEqual(letter.status, 'active');
    assert.match(letter.lastError, /customer signature missing/);
    assert.ok(!letter.storageId, 'nothing was stored');
    assert.equal(docs.find((d) => d.type === 'disbursement_invoice').status, 'active');
  });

  await t.test('render failures retry with backoff, then fail with an alert; staff can retry', async () => {
    const { loanId } = await activeLoan();
    setRenderer({ renderPdf: async () => { throw new Error('chrome crashed'); }, close: async () => {} });
    let clock = Date.now();
    for (let i = 0; i < 5; i += 1) {
      await processOnce({ loanId, now: new Date(clock) });
      clock += 3600e3; // past any backoff
    }
    const docs = await docsOf(loanId);
    for (const d of docs) assert.deepEqual([d.status, d.attempts, d.lastError], ['failed', 5, 'chrome crashed']);
    assert.ok((await db().collection('admin_inbox').where('type', '==', 'document_failed').where('requestId', '==', loanId).get()).size >= 1);

    setRenderer(fakeRenderer);
    const retry = (id, who = A) => api('POST', `/api/admin/generated-documents/${id}/retry`, { token: who.token, body: {} });
    expect(await retry(docs[0].docId, sup), 403, 'FORBIDDEN');
    assert.equal(expect(await retry(docs[0].docId), 200).status, 'pending');
    expect(await retry(docs[0].docId), 409, 'DOCUMENT_NOT_FAILED');
    assert.equal(await processOnce({ loanId }), 1);
    assert.equal((await db().doc(`documents/${docs[0].docId}`).get()).data().status, 'active');
  });

  await t.test('a crashed worker\'s claim expires and the document is picked up again', async () => {
    const { loanId } = await activeLoan();
    const [d] = await docsOf(loanId);
    await db().doc(`documents/${d.docId}`).update({ status: 'rendering', leaseUntil: new Date(Date.now() - 1000), attempts: 1 });
    await processOnce({ loanId });
    const after = (await db().doc(`documents/${d.docId}`).get()).data();
    assert.deepEqual([after.status, after.attempts], ['active', 2]);
  });
});
