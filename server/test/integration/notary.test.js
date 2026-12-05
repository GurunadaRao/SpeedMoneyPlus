// Notary documents: admin-only records kept under a customer. Run via: npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq } = require('../helpers/emu');
const L = require('../helpers/loans');
const { getFileStore } = require('../../src/loans/filestore');

test('notary documents', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, agent, db } = h;
  const adm = await admin('admin');
  const sa = await admin('super_admin');
  const uw = await admin('underwriter');
  const sup = await admin('support');
  const c = await customer(uniq('nt'));
  const other = await customer(uniq('nt'));
  const ag = await agent(uniq('nta'));

  const sign = (uid, body, who = adm) => api('POST', `/api/admin/customers/${uid}/notary/sign`, { token: who.token, body });
  const create = (uid, body, who = adm) => api('POST', `/api/admin/customers/${uid}/notary`, { token: who.token, body });
  const list = (uid, who = adm) => api('GET', `/api/admin/customers/${uid}/notary`, { token: who.token });
  const link = (docId, who = adm) => api('GET', `/api/admin/notary/${docId}/url`, { token: who.token });
  const remove = (docId, body, who = adm) => api('POST', `/api/admin/notary/${docId}/remove`, { token: who.token, body });
  const meta = { title: 'Affidavit of address', category: 'affidavit', note: 'Notarised 12 Dec' };
  // the app's whole upload: ask for a link, put the bytes where the server said, then record it
  async function upload(uid, bytes = L.pdf(), mime = 'application/pdf', extra = {}) {
    const s = expect(await sign(uid, { mime, sizeBytes: bytes.length }), 201);
    await getFileStore().put(s.fileRef, bytes);
    return { s, res: await create(uid, { docId: s.docId, fileRef: s.fileRef, ...meta, ...extra }) };
  }

  await t.test('only admins may use it: underwriter, support, agent, customer and anonymous are refused everywhere', async () => {
    for (const who of [uw, sup, ag, c]) {
      expect(await list(c.uid, who), 403, 'FORBIDDEN');
      expect(await sign(c.uid, { mime: 'application/pdf', sizeBytes: 100 }, who), 403, 'FORBIDDEN');
      expect(await create(c.uid, {}, who), 403, 'FORBIDDEN');
      expect(await link('nd_' + 'a'.repeat(24), who), 403, 'FORBIDDEN');
      expect(await remove('nd_' + 'a'.repeat(24), { reason: 'not allowed' }, who), 403, 'FORBIDDEN');
    }
    assert.equal((await api('GET', `/api/admin/customers/${c.uid}/notary`)).status, 401);
    expect(await list(c.uid, sa), 200); // super admin too
  });

  await t.test('upload: sign → put → create; the list shows it with no storage details', async () => {
    const { s, res } = await upload(c.uid);
    const doc = expect(res, 201);
    assert.match(s.fileRef, new RegExp(`^notary/${c.uid}_${s.docId}_\\d{8}T\\d{6}Z_[a-f0-9]{32}$`));
    assert.equal(s.upload.method, 'PUT');
    assert.deepEqual(Object.keys(doc).sort(), ['category', 'createdAt', 'docId', 'mime', 'note', 'sizeBytes', 'title', 'uid', 'uploadedBy']);
    assert.deepEqual([doc.mime, doc.category, doc.title, doc.uploadedBy, doc.uid], ['application/pdf', 'affidavit', 'Affidavit of address', adm.adminId, c.uid]);
    const rows = expect(await list(c.uid), 200).documents;
    assert.deepEqual(rows.map((r) => r.docId), [s.docId]);
    assert.ok(!JSON.stringify(rows).includes('fileRef') && !JSON.stringify(rows).includes('sha256'), 'no storage details in the list');
    assert.equal(expect(await list(other.uid), 200).documents.length, 0, 'another customer has none');
    const stored = (await db().doc(`notary_documents/${s.docId}`).get()).data();
    assert.match(stored.sha256, /^[a-f0-9]{64}$/);
    assert.equal(stored.sizeBytes, L.pdf().length);
    // images are accepted too; newest first
    const img = await upload(c.uid, L.jpeg(), 'image/jpeg', { title: 'Signed stamp page', category: 'other' });
    expect(img.res, 201);
    assert.deepEqual(expect(await list(c.uid), 200).documents.map((r) => r.mime), ['image/jpeg', 'application/pdf']);
  });

  await t.test('erased customer: existing papers are kept (legal records) and stay viewable/removable, new ones are refused', async () => {
    const e = await customer(uniq('nte'));
    const { s } = await upload(e.uid, L.pdf(), 'application/pdf', { title: 'Indemnity bond', category: 'indemnity_bond' });
    const pending = expect(await sign(e.uid, { mime: 'application/pdf', sizeBytes: 100 }), 201); // signed before erasure
    await getFileStore().put(pending.fileRef, L.pdf());
    await db().doc(`users/${e.uid}`).update({ accountStatus: 'erased', firstName: null, lastName: null, phone: null });
    expect(await sign(e.uid, { mime: 'application/pdf', sizeBytes: 100 }), 409, 'ACCOUNT_ERASED');
    expect(await create(e.uid, { docId: pending.docId, fileRef: pending.fileRef, ...meta }), 409, 'ACCOUNT_ERASED');
    assert.deepEqual(expect(await list(e.uid), 200).documents.map((d) => d.docId), [s.docId], 'the earlier paper is still there');
    expect(await link(s.docId), 200);
    expect(await remove(s.docId, { reason: 'Customer relationship closed' }), 200);
  });

  await t.test('sign: unknown customer, wrong type, too large, bad body', async () => {
    expect(await sign('nobody_xyz_123', { mime: 'application/pdf', sizeBytes: 100 }), 404, 'NOT_FOUND');
    expect(await sign(sup.adminId, { mime: 'application/pdf', sizeBytes: 100 }), 404, 'NOT_FOUND'); // an admin id is not a customer
    expect(await sign('..%2Fetc', { mime: 'application/pdf', sizeBytes: 100 }), 404, 'NOT_FOUND');
    for (const bad of [{}, { mime: 'text/html', sizeBytes: 100 }, { mime: 'application/pdf' }, { mime: 'application/pdf', sizeBytes: 0 }, { mime: 'application/pdf', sizeBytes: 10, extra: 1 }]) {
      expect(await sign(c.uid, bad), 400, 'VALIDATION_ERROR');
    }
    expect(await sign(c.uid, { mime: 'application/pdf', sizeBytes: 50 * 1024 * 1024 }), 422, 'FILE_TOO_LARGE');
  });

  await t.test('create: only the file the server named for THIS customer and document, only real PDF/JPEG/PNG bytes', async () => {
    const s = expect(await sign(c.uid, { mime: 'application/pdf', sizeBytes: 100 }), 201);
    expect(await create(c.uid, { docId: s.docId, fileRef: s.fileRef, ...meta }), 422, 'FILE_NOT_UPLOADED'); // nothing uploaded yet
    await getFileStore().put(s.fileRef, Buffer.from('<html><script>alert(1)</script></html>'));
    expect(await create(c.uid, { docId: s.docId, fileRef: s.fileRef, ...meta }), 422, 'UNSUPPORTED_FILE_TYPE'); // claimed PDF, is HTML

    await getFileStore().put(s.fileRef, L.pdf());
    expect(await create(other.uid, { docId: s.docId, fileRef: s.fileRef, ...meta }), 422, 'INVALID_FILE_REF'); // someone else's name
    expect(await create(c.uid, { docId: 'nd_' + 'b'.repeat(24), fileRef: s.fileRef, ...meta }), 422, 'INVALID_FILE_REF'); // another document's id
    expect(await create(c.uid, { docId: s.docId, fileRef: `loans/ln_1/aadhaar/${'a'.repeat(32)}`, ...meta }), 422, 'INVALID_FILE_REF'); // a KYC file
    expect(await create(c.uid, { docId: s.docId, fileRef: s.fileRef, ...meta, title: 'ab' }), 400, 'VALIDATION_ERROR');
    expect(await create(c.uid, { docId: s.docId, fileRef: s.fileRef, ...meta, category: 'secret' }), 400, 'VALIDATION_ERROR');
    expect(await create(c.uid, { docId: s.docId, fileRef: s.fileRef, ...meta, extra: 1 }), 400, 'VALIDATION_ERROR');

    const ok = expect(await create(c.uid, { docId: s.docId, fileRef: s.fileRef, ...meta }), 201);
    const again = expect(await create(c.uid, { docId: s.docId, fileRef: s.fileRef, ...meta }), 201);
    assert.deepEqual(again, ok, 'sending it again is harmless: same answer');
    assert.equal((await db().collection('notary_documents').where('uid', '==', c.uid).where('docId', '==', s.docId).get()).size, 1);
  });

  await t.test('view: a short-lived link, audited; remove: hides it, keeps file and trail; nothing reaches customers or agents', async () => {
    const { s } = await upload(c.uid, L.pdf(), 'application/pdf', { title: 'Power of attorney', category: 'power_of_attorney' });
    const l = expect(await link(s.docId), 200);
    assert.ok(l.url && l.expiresInSec > 0 && l.expiresInSec <= 300);
    const viewed = (await db().collection('audit_events').where('type', '==', 'notary_viewed').get()).docs.map((d) => d.data()).filter((a) => a.meta.docId === s.docId);
    assert.deepEqual([viewed.length, viewed[0].uid, viewed[0].meta.customerUid], [1, adm.adminId, c.uid]);
    expect(await link('nd_' + 'c'.repeat(24)), 404, 'NOT_FOUND');
    expect(await link('not-an-id'), 404, 'NOT_FOUND');

    // the customer's own APIs never mention it
    for (const path of ['/api/documents', '/api/me', '/api/notifications']) {
      const r = await api('GET', path, { token: c.token });
      assert.ok(!JSON.stringify(r.body ?? '').includes(s.docId), `${path} must not expose notary documents`);
    }
    assert.equal((await api('GET', `/api/admin/customers/${c.uid}/notary`, { token: c.token })).status, 403);

    expect(await remove(s.docId, { reason: 'no' }), 400, 'VALIDATION_ERROR');
    expect(await remove(s.docId, { reason: 'Uploaded under the wrong customer' }), 200);
    assert.ok(!expect(await list(c.uid), 200).documents.some((d) => d.docId === s.docId), 'gone from the list');
    expect(await link(s.docId), 404, 'NOT_FOUND');
    expect(await remove(s.docId, { reason: 'Uploaded under the wrong customer' }), 404, 'NOT_FOUND');
    const kept = (await db().doc(`notary_documents/${s.docId}`).get()).data();
    assert.ok(kept.removedAt && kept.removedBy === adm.adminId && kept.removeReason, 'record kept with who/why');
    assert.ok(await getFileStore().read(kept.fileRef, 10_000_000), 'the file itself is kept');
    const trail = (await db().collection('audit_events').get()).docs.map((d) => d.data()).filter((a) => a.meta?.docId === s.docId).map((a) => a.type).sort();
    assert.deepEqual(trail, ['notary_removed', 'notary_uploaded', 'notary_viewed']);
    L.assertNoLeak((await db().collection('audit_events').get()).docs.map((d) => d.data()).filter((a) => a.type.startsWith('notary_')));
  });
});
