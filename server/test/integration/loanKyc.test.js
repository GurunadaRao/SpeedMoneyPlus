// Phase 5: KYC uploads, encrypted identifiers, masked views, audited admin PII access. Run via: npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq } = require('../helpers/emu');
const L = require('../helpers/loans');
const { getFileStore } = require('../../src/loans/filestore');

test('loan KYC & PII', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, db, config } = h;
  const adm = await admin('admin');
  const uw = await admin('underwriter');
  const sup = await admin('support');
  const product = await L.newProduct(h, adm);
  const assetProduct = await L.newProduct(h, adm, { assetDocThresholdPaise: 1_000_000 });
  const kyc = (c, loanId, body, headers) => api('POST', `/api/loans/${loanId}/kyc`, { token: c.token, body, headers });

  await t.test('sign: server-chosen names, strict kind/type/size rules, owner only', async () => {
    const c = await customer(uniq('ks')); const loan = await L.applied(h, c, product.productId);
    const sign = (body, who = c, id = loan.loanId) => api('POST', `/api/loans/${id}/uploads/sign`, { token: who.token, body });
    const ok = expect(await sign({ kind: 'aadhaar', mime: 'image/jpeg', sizeBytes: 1000 }), 201);
    // kyc/<kind folder>/<uid>_<loanId>_<kind>_<UTC time>_<random>: traceable through IDs, no personal data in the name
    assert.match(ok.fileRef, new RegExp(`^kyc/aadhaar/${c.uid}_${loan.loanId}_aadhaar_\\d{8}T\\d{6}Z_[a-f0-9]{32}$`));
    assert.equal(ok.upload.method, 'PUT');
    assert.equal(ok.upload.headers['Content-Type'], 'image/jpeg');
    assert.notEqual(expect(await sign({ kind: 'aadhaar', mime: 'image/jpeg', sizeBytes: 1000 }), 201).fileRef, ok.fileRef, 'every request gets a fresh name');
    expect(await sign({ kind: 'selfie', mime: 'application/pdf', sizeBytes: 1000 }), 422, 'UNSUPPORTED_FILE_TYPE');
    expect(await sign({ kind: 'aadhaar', mime: 'text/html', sizeBytes: 1000 }), 422, 'UNSUPPORTED_FILE_TYPE');
    expect(await sign({ kind: 'aadhaar', mime: 'image/jpeg', sizeBytes: config.policy.maxUploadBytes + 1 }), 422, 'FILE_TOO_LARGE');
    expect(await sign({ kind: 'asset', mime: 'application/pdf', sizeBytes: 1000 }), 422, 'ASSET_NOT_REQUIRED');
    for (const bad of [{ kind: 'passport', mime: 'image/jpeg', sizeBytes: 1 }, { kind: 'pan', mime: 'image/png', sizeBytes: 0 }, { kind: 'pan', mime: 'image/png', sizeBytes: 1.5 }, { kind: 'pan', mime: 'image/png', sizeBytes: 5, path: '../x' }]) {
      expect(await sign(bad), 400, 'VALIDATION_ERROR');
    }
    const stranger = await customer(uniq('kx'));
    expect(await sign({ kind: 'aadhaar', mime: 'image/jpeg', sizeBytes: 1000 }, stranger), 404, 'NOT_FOUND');
    expect(await sign({ kind: 'aadhaar', mime: 'image/jpeg', sizeBytes: 1000 }, c, `ln_${'0'.repeat(24)}`), 404, 'NOT_FOUND');
  });

  await t.test('submit: validation and file inspection — every failure leaves nothing behind', async () => {
    const c = await customer(uniq('kv')); const loan = await L.applied(h, c, product.productId);
    const other = await customer(uniq('ko')); const otherLoan = await L.applied(h, other, product.productId);
    const good = await L.kycBody(h, c, loan.loanId);
    const withDocs = (over) => ({ ...good, documents: { ...good.documents, ...over } });

    for (const [label, body] of [
      ['bad Aadhaar checksum', { ...good, aadhaarNumber: `${L.AADHAAR.slice(0, 11)}${(Number(L.AADHAAR[11]) + 1) % 10}` }],
      ['Aadhaar starting with 1', { ...good, aadhaarNumber: '123412341234' }],
      ['bad PAN holder type', { ...good, panNumber: 'ABCDE1234F' }],
      ['short PAN', { ...good, panNumber: 'ABCPE123F' }],
      ['unknown field', { ...good, status: 'APPROVED' }],
      ['unknown document kind', { ...good, documents: { ...good.documents, passport: { fileRef: 'x' } } }],
      ['missing selfie', { ...good, documents: { aadhaar: good.documents.aadhaar, pan: good.documents.pan, signature: good.documents.signature } }],
    ]) assert.equal((await kyc(c, loan.loanId, body)).status, 400, label);

    expect(await kyc(c, loan.loanId, withDocs({ selfie: { fileRef: `kyc/selfies/u1_${loan.loanId}_selfie_20260101T000000Z_${'a'.repeat(32)}` } })), 422, 'FILE_NOT_UPLOADED');
    expect(await kyc(c, loan.loanId, withDocs({ selfie: { fileRef: `kyc/selfies/u1_${otherLoan.loanId}_selfie_20260101T000000Z_${'a'.repeat(32)}` } })), 422, 'INVALID_FILE_REF'); // someone else's loan
    expect(await kyc(c, loan.loanId, withDocs({ selfie: good.documents.pan })), 422, 'INVALID_FILE_REF'); // a file of another kind
    expect(await kyc(c, loan.loanId, withDocs({ selfie: { fileRef: '../../../etc/passwd' } })), 422, 'INVALID_FILE_REF');

    const fake = await L.upload(h, c, loan.loanId, 'selfie', Buffer.from('<html><script>alert(1)</script></html>'), 'image/jpeg');
    expect(await kyc(c, loan.loanId, withDocs({ selfie: { fileRef: fake } })), 422, 'UNSUPPORTED_FILE_TYPE'); // not really a JPEG
    const pdfSelfie = await L.upload(h, c, loan.loanId, 'selfie', L.jpeg(), 'image/jpeg');
    await getFileStore().put(pdfSelfie, L.pdf()); // a PDF swapped in after signing
    expect(await kyc(c, loan.loanId, withDocs({ selfie: { fileRef: pdfSelfie } })), 422, 'UNSUPPORTED_FILE_TYPE');
    const huge = await L.upload(h, c, loan.loanId, 'selfie', L.jpeg(), 'image/jpeg');
    await getFileStore().put(huge, Buffer.concat([L.jpeg(), Buffer.alloc(config.policy.maxUploadBytes)]));
    expect(await kyc(c, loan.loanId, withDocs({ selfie: { fileRef: huge } })), 422, 'FILE_TOO_LARGE');
    const same = L.jpeg('same');
    const a = await L.upload(h, c, loan.loanId, 'aadhaar', same); const s = await L.upload(h, c, loan.loanId, 'selfie', same);
    expect(await kyc(c, loan.loanId, withDocs({ aadhaar: { fileRef: a }, selfie: { fileRef: s } })), 422, 'DUPLICATE_DOCUMENT');

    expect(await kyc(other, loan.loanId, good), 404, 'NOT_FOUND'); // not the owner
    assert.equal((await db().collection('loan_documents').where('loanId', '==', loan.loanId).get()).size, 0, 'no document records');
    assert.equal((await db().doc(`loan_pii/${loan.loanId}`).get()).exists, false, 'no PII record');
    assert.equal((await db().doc(`loans/${loan.loanId}`).get()).data().checklist.documentsSubmitted, false);
  });

  let cust; let loan; let submitted;
  await t.test('submit: identifiers are encrypted, only masked forms are stored on the loan, nothing leaks', async () => {
    cust = await customer(uniq('kk')); loan = await L.applied(h, cust, product.productId);
    const body = await L.kycBody(h, cust, loan.loanId);
    const H = { 'Idempotency-Key': uniq('kyc_').padEnd(14, 'x') };
    submitted = expect(await kyc(cust, loan.loanId, body, H), 200);
    assert.equal(submitted.checklist.documentsSubmitted, true);
    assert.deepEqual(submitted.kyc, { aadhaarMasked: `XXXX XXXX ${L.AADHAAR.slice(-4)}`, panMasked: `XXXXXX${L.PAN.slice(-4)}` });
    assert.equal(submitted.version, 2);
    L.assertNoLeak(submitted);

    const stored = (await db().doc(`loans/${loan.loanId}`).get()).data();
    L.assertNoLeak(stored);
    const pii = (await db().doc(`loan_pii/${loan.loanId}`).get()).data();
    assert.match(pii.aadhaar, /^pii1:1:/);
    assert.match(pii.pan, /^pii1:1:/);
    L.assertNoLeak(pii);
    const docs = (await db().collection('loan_documents').where('loanId', '==', loan.loanId).get()).docs.map((d) => d.data());
    assert.deepEqual(docs.map((d) => d.kind).sort(), ['aadhaar', 'pan', 'selfie', 'signature']);
    assert.ok(docs.every((d) => d.state === 'submitted' && d.sha256.length === 64 && d.purgePending === false));
    assert.equal(docs.find((d) => d.kind === 'pan').mime, 'image/png', 'type comes from the bytes');

    L.assertNoLeak((await db().collection('audit_events').where('uid', '==', cust.uid).get()).docs.map((d) => d.data()));
    L.assertNoLeak((await db().collection(`loan_timeline/${loan.loanId}/events`).get()).docs.map((d) => d.data()));
    L.assertNoLeak((await db().collection('admin_inbox').where('requestId', '==', loan.loanId).get()).docs.map((d) => d.data()));

    assert.equal(expect(await kyc(cust, loan.loanId, body, H), 200).version, 2, 'replay returns the stored answer');
    expect(await kyc(cust, loan.loanId, await L.kycBody(h, cust, loan.loanId)), 409, 'ALREADY_SUBMITTED');
    L.assertNoLeak(expect(await api('GET', `/api/loans/${loan.loanId}`, { token: cust.token }), 200));
  });

  await t.test('products with an asset-document threshold require that document', async () => {
    const c = await customer(uniq('ka')); const l = await L.applied(h, c, assetProduct.productId);
    assert.equal(l.assetDocRequired, true);
    expect(await kyc(c, l.loanId, await L.kycBody(h, c, l.loanId)), 422, 'ASSET_DOC_REQUIRED');
    const ok = expect(await kyc(c, l.loanId, await L.kycBody(h, c, l.loanId, { withAsset: true })), 200);
    assert.equal(ok.checklist.documentsSubmitted, true);
    assert.equal((await db().collection('loan_documents').where('loanId', '==', l.loanId).get()).size, 5);
    // a loan that does not need an asset document cannot even get an upload link for one (covered in the sign test),
    // and a submission naming one anyway is refused
    const plain = await customer(uniq('kb')); const pl = await L.applied(h, plain, product.productId);
    const body = await L.kycBody(h, plain, pl.loanId);
    expect(await kyc(plain, pl.loanId, { ...body, documents: { ...body.documents, asset: { fileRef: `kyc/assets/u1_${pl.loanId}_asset_20260101T000000Z_${'b'.repeat(32)}` } } }), 422, 'ASSET_NOT_REQUIRED');
  });

  await t.test('admin views: allow-listed and masked; list, filter and paginate', async () => {
    const detail = expect(await api('GET', `/api/admin/loans/${loan.loanId}`, { token: sup.token }), 200); // support can read masked data
    L.assertNoLeak(detail);
    assert.equal(detail.loan.uid, cust.uid);
    assert.equal(detail.documents.length, 4);
    for (const d of detail.documents) assert.deepEqual(Object.keys(d).sort(), ['createdAt', 'docId', 'kind', 'mime', 'sizeBytes', 'state']); // no fileRef, no hash
    assert.ok(!JSON.stringify(detail).includes('loans/ln_'), 'no storage paths');

    const page1 = expect(await api('GET', '/api/admin/loans?limit=2', { token: sup.token }), 200);
    assert.equal(page1.loans.length, 2);
    assert.ok(page1.nextCursor);
    const page2 = expect(await api('GET', `/api/admin/loans?limit=2&cursor=${page1.nextCursor}`, { token: sup.token }), 200);
    assert.ok(page2.loans.every((l) => !page1.loans.some((p) => p.loanId === l.loanId)), 'pages do not overlap');
    for (const item of page1.loans) {
      assert.ok(!('nominee' in item) && !('employment' in item) && !('kyc' in item) && !('quote' in item), 'the list carries no personal details');
      // queue cards: applicant name + masked phone only, never the full number
      assert.ok('applicant' in item && 'agentName' in item);
      if (item.applicant.phoneMasked) assert.match(item.applicant.phoneMasked, /^XXXXXX\d{4}$/);
      assert.ok(!/\+91\d{10}/.test(JSON.stringify(item)), 'no full phone number in the list');
    }
    const mine = page1.loans.concat(page2.loans).find((l) => l.loanId === loan.loanId);
    if (mine) assert.equal(mine.applicant.name, 'Priya Sharma'); // from the onboarding profile
    const only = expect(await api('GET', '/api/admin/loans?status=UNDER_REVIEW&limit=50', { token: sup.token }), 200);
    assert.ok(only.loans.every((l) => l.status === 'UNDER_REVIEW'));
    for (const q of ['status=NOPE', 'limit=0', 'limit=999', 'cursor=abc', 'extra=1']) expect(await api('GET', `/api/admin/loans?${q}`, { token: sup.token }), 400, 'VALIDATION_ERROR');
    expect(await api('GET', '/api/admin/loans'), 401);
    expect(await api('GET', '/api/admin/loans', { token: cust.token }), 403, 'FORBIDDEN');
    for (const id of ['x', `ln_${'0'.repeat(24)}`]) expect(await api('GET', `/api/admin/loans/${id}`, { token: sup.token }), 404, 'NOT_FOUND');
  });

  await t.test('full identifiers: pii.read only, audited before the data is returned, never cached', async () => {
    // Count only this loan's views: other test files view PII on their own loans in parallel.
    const viewsOfThisLoan = async () => (await db().collection('audit_events').where('type', '==', 'pii_viewed').get()).docs.map((d) => d.data()).filter((a) => a.meta.loanId === loan.loanId);
    const before = (await viewsOfThisLoan()).length;
    expect(await api('GET', `/api/admin/loans/${loan.loanId}/pii`, { token: sup.token }), 403, 'FORBIDDEN');
    expect(await api('GET', `/api/admin/loans/${loan.loanId}/pii`, { token: cust.token }), 403, 'FORBIDDEN');
    expect(await api('GET', `/api/admin/loans/${loan.loanId}/pii`), 401);
    assert.equal((await viewsOfThisLoan()).length, before, 'denied requests are not "views"');

    const out = expect(await api('GET', `/api/admin/loans/${loan.loanId}/pii`, { token: uw.token }), 200);
    assert.deepEqual(out, { nomineePhone: '+919876501234', aadhaarNumber: L.AADHAAR, panNumber: L.PAN });
    const audits = await viewsOfThisLoan();
    assert.equal(audits.length, before + 1);
    const mine = audits.find((a) => a.uid === uw.adminId);
    assert.deepEqual(mine.meta, { loanId: loan.loanId, fields: ['aadhaar', 'pan', 'nomineePhone'] }); // which fields, never their values
    L.assertNoLeak(audits);
    const res = await fetch(`${h.base}/api/admin/loans/${loan.loanId}/pii`, { headers: { Authorization: `Bearer ${uw.token}` } });
    assert.equal(res.headers.get('cache-control'), 'no-store');
    expect(await api('GET', `/api/admin/loans/ln_${'0'.repeat(24)}/pii`, { token: uw.token }), 404, 'NOT_FOUND');
  });

  await t.test('document links: pii.read only, short-lived, audited, tied to their own loan', async () => {
    const { documents } = expect(await api('GET', `/api/admin/loans/${loan.loanId}`, { token: uw.token }), 200);
    const docId = documents[0].docId;
    const url = (id, token, did = docId) => api('GET', `/api/admin/loans/${id}/documents/${did}/url`, { token });
    expect(await url(loan.loanId, sup.token), 403, 'FORBIDDEN');
    expect(await url(loan.loanId, cust.token), 403, 'FORBIDDEN');
    const ok = expect(await url(loan.loanId, uw.token), 200);
    assert.match(ok.url, /^memory:\/\/kyc\/(aadhaar|pan|selfies|signatures|assets)\/[^?]*_SML[0-9A-Z]{9}_/);
    assert.equal(ok.expiresInSec, config.policy.documentUrlTtlSec);
    const audited = (await db().collection('audit_events').where('type', '==', 'document_viewed').where('uid', '==', uw.adminId).get()).docs.map((d) => d.data());
    assert.ok(audited.some((a) => a.meta.docId === docId && a.meta.loanId === loan.loanId));
    const other = await customer(uniq('kz')); const otherLoan = await L.applied(h, other, product.productId);
    expect(await url(otherLoan.loanId, uw.token), 404, 'NOT_FOUND'); // a document id cannot be read through a different loan
    expect(await url(loan.loanId, uw.token, 'doc_nope'), 404, 'NOT_FOUND');
    await db().doc(`loan_documents/${docId}`).update({ fileRef: null });
    expect(await url(loan.loanId, uw.token), 410, 'DOCUMENT_PURGED');
  });

  await t.test('encryption is bound to the record: swapped ciphertext cannot be read, and purged data stays purged', async () => {
    const c2 = await customer(uniq('kt')); const l2 = await L.applied(h, c2, product.productId);
    await L.submittedKyc(h, c2, l2.loanId);
    const p1 = (await db().doc(`loan_pii/${loan.loanId}`).get()).data();
    await db().doc(`loan_pii/${l2.loanId}`).update({ aadhaar: p1.aadhaar }); // copy loan 1's token onto loan 2
    const r = await api('GET', `/api/admin/loans/${l2.loanId}/pii`, { token: uw.token });
    assert.equal(r.status, 500);
    assert.equal(r.body.error.code, 'PII_DECRYPT_FAILED');
    assert.ok(!('aadhaarNumber' in r.body) && !('panNumber' in r.body), 'no partial data');
    L.assertNoLeak(r.text);
    assert.ok(!/aadhaar|tamper|key|auth/i.test(r.body.error.message || ''), 'no detail about why');
    await db().doc(`loans/${l2.loanId}`).update({ piiPurged: true });
    expect(await api('GET', `/api/admin/loans/${l2.loanId}/pii`, { token: uw.token }), 410, 'PII_PURGED');
  });
});
