// Phase 6: return / resubmit / clear, approve, reject (+cool-down, reset). Run via: npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq, idem } = require('../helpers/emu');
const L = require('../helpers/loans');
const verhoeff = require('../../src/lib/verhoeff');
const { getFileStore } = require('../../src/loans/filestore');

const OTHER_AADHAAR = (() => { const base = '99994105706'; return base + verhoeff.checkDigit(base); })();

test('loan review', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, db } = h;
  const adm = await admin('admin');
  const adm2 = await admin('admin', `admin2-${uniq('a')}@loan-test.in`);
  const uw = await admin('underwriter');
  const sup = await admin('support');
  const product = await L.newProduct(h, adm);

  const post = (path, token, body) => api('POST', path, { token, body });
  const ret = (loanId, fields, who = uw, over = {}) => post(`/api/admin/loans/${loanId}/return`, who.token, { fields, reason: 'Image is blurry, please retake', ...over });
  const mine = async (c, loanId) => expect(await api('GET', `/api/loans/${loanId}`, { token: c.token }), 200);
  const docsOf = async (loanId) => (await db().collection('loan_documents').where('loanId', '==', loanId).get()).docs.map((d) => d.data());
  const resubmit = (c, loanId, body, headers) => api('POST', `/api/loans/${loanId}/resubmit`, { token: c.token, body, headers });
  const fresh = async (kyc = true, over = {}) => {
    const c = await customer(uniq('rv'), over); const loan = await L.applied(h, c, product.productId);
    if (kyc) await L.submittedKyc(h, c, loan.loanId);
    return { c, loanId: loan.loanId };
  };

  await t.test('permissions: only staff with the right permission can act; nobody else', async () => {
    const { c, loanId } = await fresh();
    for (const [path, body] of [['return', { fields: ['selfie'], reason: 'blurry photo' }], ['clear-return', { fields: ['selfie'] }], ['approve', {}], ['reject', { remarks: 'not eligible' }]]) {
      assert.equal((await post(`/api/admin/loans/${loanId}/${path}`, sup.token, body)).status, 403, `support ${path}`);
      assert.equal((await post(`/api/admin/loans/${loanId}/${path}`, c.token, body)).status, 403, `customer ${path}`);
      assert.equal((await post(`/api/admin/loans/${loanId}/${path}`, undefined, body)).status, 401, `anonymous ${path}`);
    }
    assert.equal((await mine(c, loanId)).status, 'UNDER_REVIEW', 'nothing changed');
  });

  await t.test('return: validated, limited to what can still change, notifies without details', async () => {
    const { c, loanId } = await fresh();
    for (const body of [{ fields: [], reason: 'blurry photo' }, { fields: ['uid'], reason: 'blurry photo' }, { fields: ['selfie'], reason: 'no' }, { fields: ['selfie'], reason: 'blurry photo', extra: 1 }, { fields: ['selfie'] }]) {
      assert.equal((await post(`/api/admin/loans/${loanId}/return`, uw.token, body)).status, 400, JSON.stringify(body));
    }
    expect(await ret(loanId, ['asset']), 409, 'FIELD_NOT_RETURNABLE'); // no asset document on this loan
    expect(await ret(loanId, ['bank']), 409, 'FIELD_NOT_RETURNABLE'); // no bank details yet
    expect(await post(`/api/admin/loans/ln_${'0'.repeat(24)}/return`, uw.token, { fields: ['selfie'], reason: 'blurry photo' }), 404, 'NOT_FOUND');
    const noKyc = await fresh(false);
    expect(await ret(noKyc.loanId, ['selfie']), 409, 'FIELD_NOT_RETURNABLE'); // nothing submitted yet

    const before = await mine(c, loanId);
    const out = expect(await ret(loanId, ['aadhaar', 'selfie'], uw, { note: 'Use daylight' }), 200);
    assert.equal(out.loan.version, before.version + 1);
    assert.deepEqual(out.loan.returns.map((r) => r.field).sort(), ['aadhaar', 'selfie']);
    assert.ok(out.loan.returns.every((r) => r.by === uw.adminId), 'staff see who returned it');
    const view = await mine(c, loanId);
    assert.deepEqual(view.returns.map((r) => r.field).sort(), ['aadhaar', 'selfie']);
    assert.ok(view.returns.every((r) => r.reason === 'Image is blurry, please retake' && !('by' in r)), 'the customer sees why, not who');
    assert.deepEqual((await docsOf(loanId)).filter((d) => d.state === 'returned').map((d) => d.kind).sort(), ['aadhaar', 'selfie']);
    expect(await ret(loanId, ['selfie']), 409, 'ALREADY_RETURNED');
    expect(await post(`/api/admin/loans/${loanId}/approve`, uw.token), 409, 'OPEN_RETURNS');

    const notes = (await db().collection(`users/${c.uid}/notifications`).where('type', '==', 'loan_returned').get()).docs.map((d) => d.data());
    assert.equal(notes.length, 1);
    assert.ok(!JSON.stringify(notes).includes('blurry') && !JSON.stringify(notes).includes('aadhaar'), 'the notification names no document and no reason');
    const events = expect(await api('GET', `/api/loans/${loanId}/timeline`, { token: c.token }), 200).events;
    assert.ok(events.some((e) => e.type === 'returned'));
    const audit = (await db().collection('audit_events').where('type', '==', 'loan_fields_returned').where('uid', '==', uw.adminId).get()).docs.map((d) => d.data());
    assert.ok(audit.some((a) => a.meta.loanId === loanId && a.meta.fields.length === 2) && !JSON.stringify(audit).includes('blurry'), 'audit keeps field names only');
  });

  await t.test('resubmit: only returned items, current version, a genuinely new file', async () => {
    const { c, loanId } = await fresh();
    expect(await ret(loanId, ['aadhaar', 'selfie']), 200);
    const v = (await mine(c, loanId)).version;
    const stranger = await customer(uniq('rs'));
    const newAadhaar = { fileRef: await L.upload(h, c, loanId, 'aadhaar', L.jpeg()) };
    const newSelfie = { fileRef: await L.upload(h, c, loanId, 'selfie', L.jpeg()) };

    assert.equal((await resubmit(c, loanId, { expectedVersion: v })).status, 400, 'nothing to resubmit');
    assert.equal((await resubmit(c, loanId, { expectedVersion: v, status: 'APPROVED', documents: { aadhaar: newAadhaar } })).status, 400, 'unknown field');
    expect(await resubmit(c, loanId, { expectedVersion: v + 1, documents: { aadhaar: newAadhaar } }), 409, 'VERSION_CONFLICT');
    const panRef = { fileRef: await L.upload(h, c, loanId, 'pan', L.jpeg()) };
    expect(await resubmit(c, loanId, { expectedVersion: v, documents: { pan: panRef } }), 409, 'FIELD_NOT_RETURNED'); // pan was never returned
    expect(await resubmit(c, loanId, { expectedVersion: v, panNumber: L.PAN }), 409, 'FIELD_NOT_RETURNED');
    expect(await resubmit(stranger, loanId, { expectedVersion: v, documents: { aadhaar: newAadhaar } }), 404, 'NOT_FOUND');

    const returned = (await docsOf(loanId)).find((d) => d.kind === 'selfie' && d.state === 'returned');
    const sameBytes = { fileRef: await L.upload(h, c, loanId, 'selfie', getFileStore().files.get(returned.fileRef)) };
    expect(await resubmit(c, loanId, { expectedVersion: v, documents: { selfie: sameBytes } }), 422, 'SAME_DOCUMENT');
    const panDoc = (await docsOf(loanId)).find((d) => d.kind === 'pan');
    const dupOfPan = { fileRef: await L.upload(h, c, loanId, 'selfie', getFileStore().files.get(panDoc.fileRef), 'image/png') };
    expect(await resubmit(c, loanId, { expectedVersion: v, documents: { selfie: dupOfPan } }), 422, 'DUPLICATE_DOCUMENT');
    assert.equal((await mine(c, loanId)).version, v, 'failed attempts change nothing');

    const H = idem();
    const ok = expect(await resubmit(c, loanId, { expectedVersion: v, documents: { aadhaar: newAadhaar, selfie: newSelfie } }, H), 200);
    assert.equal(ok.version, v + 1);
    assert.deepEqual(ok.returns, []);
    const docs = await docsOf(loanId);
    assert.deepEqual(docs.filter((d) => d.state === 'superseded').map((d) => [d.kind, d.purgePending]).sort(), [['aadhaar', true], ['selfie', true]]);
    assert.equal(docs.filter((d) => d.state === 'submitted').length, 4);
    assert.equal(expect(await resubmit(c, loanId, { expectedVersion: v, documents: { aadhaar: newAadhaar, selfie: newSelfie } }, H), 200).version, v + 1, 'replay');
    assert.equal(expect(await post(`/api/admin/loans/${loanId}/approve`, uw.token), 200).loan.status, 'APPROVED', 'approvable again');
  });

  await t.test('resubmit: identifiers and nominee are corrected without leaking anything', async () => {
    const { c, loanId } = await fresh(true, { phone: '+919700000001' });
    expect(await ret(loanId, ['aadhaarNumber', 'nominee']), 200);
    const v = (await mine(c, loanId)).version;
    expect(await resubmit(c, loanId, { expectedVersion: v, aadhaarNumber: `${L.AADHAAR.slice(0, 11)}${(Number(L.AADHAAR[11]) + 1) % 10}` }), 400, 'VALIDATION_ERROR');
    expect(await resubmit(c, loanId, { expectedVersion: v, nominee: { name: 'Meena Sharma', phone: '9700000001', relationship: 'parent' } }), 422, 'INVALID_NOMINEE_PHONE'); // the applicant's own number
    const ok = expect(await resubmit(c, loanId, { expectedVersion: v, aadhaarNumber: OTHER_AADHAAR, nominee: { name: 'Meena Sharma', phone: '9700000002', relationship: 'parent' } }), 200);
    assert.equal(ok.kyc.aadhaarMasked, `XXXX XXXX ${OTHER_AADHAAR.slice(-4)}`);
    assert.deepEqual(ok.nominee, { name: 'Meena Sharma', phoneMasked: 'XXXXXX0002', relationship: 'parent' });
    assert.equal(expect(await api('GET', `/api/admin/loans/${loanId}/pii`, { token: uw.token }), 200).nomineePhone, '+919700000002', 'the corrected nominee number is re-encrypted');
    L.assertNoLeak(ok, [OTHER_AADHAAR, L.AADHAAR]);
    assert.equal(expect(await api('GET', `/api/admin/loans/${loanId}/pii`, { token: uw.token }), 200).aadhaarNumber, OTHER_AADHAAR, 'the encrypted record was replaced');
    L.assertNoLeak((await db().collection('audit_events').get()).docs.map((d) => d.data()), [OTHER_AADHAAR]);
  });

  await t.test('clear-return: withdraws a request and restores the document', async () => {
    const { c, loanId } = await fresh();
    expect(await ret(loanId, ['pan']), 200);
    expect(await post(`/api/admin/loans/${loanId}/clear-return`, uw.token, { fields: ['selfie'] }), 409, 'FIELD_NOT_RETURNED');
    expect(await post(`/api/admin/loans/${loanId}/clear-return`, uw.token, { fields: [] }), 400, 'VALIDATION_ERROR');
    const out = expect(await post(`/api/admin/loans/${loanId}/clear-return`, uw.token, { fields: ['pan'] }), 200);
    assert.deepEqual(out.loan.returns, []);
    assert.equal((await docsOf(loanId)).find((d) => d.kind === 'pan').state, 'submitted');
    assert.deepEqual((await mine(c, loanId)).returns, []);
  });

  await t.test('approve: once, with documents, no open returns; records the approver and activates the account', async () => {
    const noKyc = await fresh(false);
    expect(await post(`/api/admin/loans/${noKyc.loanId}/approve`, uw.token), 409, 'DOCUMENTS_MISSING');
    const { c, loanId } = await fresh();
    const out = expect(await post(`/api/admin/loans/${loanId}/approve`, uw.token), 200);
    assert.equal(out.loan.status, 'APPROVED');
    assert.equal(out.loan.checklist.kycVerified, true);
    assert.equal(out.loan.review.kycVerifiedBy, uw.adminId);
    assert.ok(out.documents.every((d) => d.state === 'accepted'));
    const user = (await db().doc(`users/${c.uid}`).get()).data();
    assert.equal(user.accountStatus, 'active');
    assert.ok(user.kycVerifiedAt);
    const view = await mine(c, loanId);
    assert.equal(view.status, 'APPROVED');
    assert.ok(!('review' in view) && !('uid' in view), 'the customer never sees reviewer ids');
    assert.equal((await db().collection(`users/${c.uid}/notifications`).where('type', '==', 'loan_approved').get()).size, 1);
    expect(await post(`/api/admin/loans/${loanId}/approve`, uw.token), 409, 'ILLEGAL_TRANSITION');
    expect(await ret(loanId, ['selfie']), 409, 'FIELD_NOT_RETURNABLE'); // verified documents are final
    expect(await ret(loanId, ['nominee']), 200); // the nominee can still be corrected before signing
  });

  await t.test('approve: reviewers racing — exactly one wins', async () => {
    const { loanId } = await fresh();
    const rs = await Promise.all([post(`/api/admin/loans/${loanId}/approve`, uw.token), post(`/api/admin/loans/${loanId}/approve`, adm.token), post(`/api/admin/loans/${loanId}/approve`, adm2.token)]);
    assert.deepEqual(rs.map((r) => r.status).sort(), [200, 409, 409], rs.map((r) => r.text).join(' | '));
    assert.equal((await db().collection('audit_events').where('type', '==', 'loan_approved').get()).docs.filter((d) => d.data().meta.loanId === loanId).length, 1);
  });

  await t.test('reject: needs remarks, frees the lock, starts the cool-down, is terminal', async () => {
    const { c, loanId } = await fresh();
    for (const body of [{}, { remarks: 'no' }, { remarks: 'valid remarks', extra: 1 }]) assert.equal((await post(`/api/admin/loans/${loanId}/reject`, uw.token, body)).status, 400);
    const out = expect(await post(`/api/admin/loans/${loanId}/reject`, uw.token, { remarks: 'Income could not be verified' }), 200);
    assert.equal(out.loan.status, 'REJECTED');
    const view = await mine(c, loanId);
    assert.equal(view.rejectionReason, 'Income could not be verified');
    const lp = (await db().doc(`lending_profiles/${c.uid}`).get()).data();
    assert.equal(lp.activeLoanId, null);
    assert.equal(lp.rejectionCount, 1);
    assert.ok(lp.cooldownUntil.toMillis() > Date.now() + 29 * 864e5, '30-day cool-down');
    const stored = (await db().doc(`loans/${loanId}`).get()).data();
    assert.ok(stored.piiPurgeAt === null && stored.piiPurged === false);
    expect(await api('POST', '/api/loans', { token: c.token, headers: idem(), body: L.applyBody(product.productId) }), 403, 'REAPPLY_COOLDOWN');
    expect(await post(`/api/admin/loans/${loanId}/reject`, uw.token, { remarks: 'Income could not be verified' }), 409, 'ILLEGAL_TRANSITION');
    expect(await post(`/api/admin/loans/${loanId}/approve`, uw.token), 409, 'ILLEGAL_TRANSITION');
    expect(await ret(loanId, ['selfie']), 409, 'LOAN_CLOSED_FOR_CHANGES');
    assert.ok(!JSON.stringify((await db().collection('audit_events').where('type', '==', 'loan_rejected').get()).docs.map((d) => d.data())).includes('Income could not'), 'remarks are not copied into the audit trail');
    const notes = (await db().collection(`users/${c.uid}/notifications`).where('type', '==', 'loan_rejected').get()).docs.map((d) => d.data());
    assert.ok(!JSON.stringify(notes).includes('Income'), 'the push text carries no reason');
  });

  await t.test('rejection cap: three strikes block applying until a senior admin resets it', async () => {
    const c = await customer(uniq('rc'));
    await db().doc(`lending_profiles/${c.uid}`).set({ uid: c.uid, activeLoanId: null, rejectionCount: 3, cooldownUntil: null, version: 1 });
    expect(await api('POST', '/api/loans', { token: c.token, headers: idem(), body: L.applyBody(product.productId) }), 403, 'REAPPLY_LIMIT');
    for (const who of [uw, sup]) expect(await post(`/api/admin/customers/${c.uid}/lending-reset`, who.token, {}), 403, 'FORBIDDEN');
    expect(await post('/api/admin/customers/bad%20uid/lending-reset', adm.token, {}), 404, 'NOT_FOUND');
    expect(await post(`/api/admin/customers/${c.uid}/lending-reset`, adm.token, {}), 200);
    expect(await api('POST', '/api/loans', { token: c.token, headers: idem(), body: L.applyBody(product.productId) }), 201);
    assert.ok((await db().collection('audit_events').where('type', '==', 'lending_reset').get()).docs.some((d) => d.data().uid === adm.adminId));
  });
});
