// Signed file links (src/files/links.js), the KYC storage layout, and the Cloudinary file store (SDK faked: no network).
process.env.NODE_ENV = 'test';
const test = require('node:test');
const assert = require('node:assert');
const express = require('express');
const config = require('../src/config');
const links = require('../src/files/links');
const { MemoryFileStore, CloudinaryFileStore, setFileStore } = require('../src/loans/filestore');
const { MemoryDocStore, setDocStore } = require('../src/documents/store');
const { newFileRef, fileRefPattern } = require('../src/loans/kyc.service');

const files = new MemoryFileStore();
const docs = new MemoryDocStore();
const jpeg = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3]);

let server;
test.before(() => { server = express().use('/files', links.router).listen(0); });
test.after(() => server.close());
test.beforeEach(() => {
  setFileStore(files);
  setDocStore(docs);
  config.publicUrl = `http://127.0.0.1:${server.address().port}`;
});
test.afterEach(() => { config.publicUrl = null; });

const put = (url, body = jpeg) => fetch(url, { method: 'PUT', headers: { 'Content-Type': 'image/jpeg', Connection: 'close' }, body });

test('KYC layout: kyc/<folder per kind>/<uid>_<loanId>_<kind>_<UTC time>_<random>; IDs only, bound to the loan', () => {
  const at = new Date('2026-12-03T10:15:00.123Z');
  const folders = { aadhaar: 'aadhaar', pan: 'pan', selfie: 'selfies', signature: 'signatures', asset: 'assets' };
  for (const [kind, folder] of Object.entries(folders)) {
    const ref = newFileRef('wKGEUns4mZ6eqe1oVmbz464CD85u', 'ln_228387bf7ffb1abada998e72', kind, at);
    assert.match(ref, new RegExp(`^kyc/${folder}/wKGEUns4mZ6eqe1oVmbz464CD85u_ln_228387bf7ffb1abada998e72_${kind}_20261203T101500Z_[a-f0-9]{32}$`));
    assert.ok(fileRefPattern('ln_228387bf7ffb1abada998e72', kind).test(ref));
    assert.ok(!fileRefPattern('ln_000000000000000000000000', kind).test(ref), 'another loan');
  }
  const selfie = newFileRef('u1', 'ln_1', 'selfie');
  assert.ok(!fileRefPattern('ln_1', 'pan').test(selfie), 'another kind');
  assert.notEqual(newFileRef('u1', 'ln_1', 'pan', at), newFileRef('u1', 'ln_1', 'pan', at), 'unique even in the same second');
});

test('off without a public URL: memory:// links as before', async () => {
  config.publicUrl = null;
  assert.match((await files.signUpload({ fileRef: 'kyc/aadhaar/x', mime: 'image/jpeg' })).url, /^memory:\/\//);
  assert.match(await docs.signedUrl('agreement_ln_1', 60), /^memory:\/\//);
});

test('upload relay: the signed PUT stores the bytes in the file store; a read link serves them (memory store)', async () => {
  const up = await files.signUpload({ fileRef: 'kyc/aadhaar/u1_ln_1_aadhaar', mime: 'image/jpeg' });
  assert.match(up.url, /\/files\/upload\//);
  assert.strictEqual((await put(up.url)).status, 200);
  assert.deepStrictEqual(files.files.get('kyc/aadhaar/u1_ln_1_aadhaar'), jpeg);
  const res = await fetch(await files.signedReadUrl('kyc/aadhaar/u1_ln_1_aadhaar', 120));
  assert.strictEqual(res.status, 200);
  assert.strictEqual(res.headers.get('content-type'), 'image/jpeg');
});

test('a link only works for its own method, object and lifetime', async () => {
  const up = (await files.signUpload({ fileRef: 'kyc/pan/u1_ln_2_pan', mime: 'image/jpeg' })).url;
  assert.strictEqual((await fetch(up)).status, 403); // an upload link cannot read
  assert.strictEqual((await put(up.replace('ln_2', 'ln_3'))).status, 403); // another object
  assert.strictEqual((await put(up.replace(/sig=[0-9a-f]{4}/, 'sig=0000'))).status, 403); // tampered
  assert.strictEqual((await put(links.url('upload', 'kyc/pan/u1_ln_2_pan', 'PUT', -5))).status, 403); // expired
  assert.strictEqual((await fetch(`${config.publicUrl}/files/constructor/x?m=GET&exp=9999999999&sig=00`)).status, 403);
  assert.strictEqual((await put((await files.signUpload({ fileRef: 'kyc/pan/big', mime: 'image/jpeg' })).url, Buffer.alloc(config.policy.maxUploadBytes + 1))).status, 413);
  assert.strictEqual(files.files.has('kyc/pan/u1_ln_3_pan'), false);
});

test('generated PDFs (agreement) are downloadable in local testing', async () => {
  await docs.put('agreement_ln_1', Buffer.from('%PDF-1.7 x'));
  const res = await fetch(await docs.signedUrl('agreement_ln_1', 300));
  assert.strictEqual(res.status, 200);
  assert.strictEqual(res.headers.get('content-type'), 'application/pdf');
  assert.strictEqual((await fetch(await docs.signedUrl('missing', 300))).status, 404);
});

test('Cloudinary store: private raw files under speedmoney/<ref>, never overwritten; relay upload; signed reads', async () => {
  const calls = [];
  const store = new CloudinaryFileStore('cloudinary://key:secret@demo-cloud');
  store.sdk = {
    uploader: {
      upload_stream: (opts, cb) => ({ end: (buf) => { calls.push(['upload', opts, buf.length]); cb(null, { public_id: opts.public_id }); } }),
      destroy: async (id, opts) => calls.push(['destroy', id, opts]),
    },
    utils: { private_download_url: (id, fmt, opts) => `https://api.cloudinary.test/download?public_id=${encodeURIComponent(id)}&type=${opts.type}&exp=${opts.expires_at}` },
  };
  setFileStore(store);
  const ref = newFileRef('u1', 'ln_1', 'signature');

  const up = await store.signUpload({ fileRef: ref, mime: 'image/png' });
  assert.ok(up.url.startsWith(`${config.publicUrl}/files/upload/`), 'the client uploads to this server, never with the API secret');
  assert.strictEqual((await put(up.url)).status, 200);
  assert.deepStrictEqual(calls[0], ['upload', { resource_type: 'raw', type: 'private', public_id: `speedmoney/${ref}`, overwrite: false }, jpeg.length]);
  assert.match(ref, /^kyc\/signatures\//);

  const link = await store.signedReadUrl(ref, 120);
  assert.match(link, /type=private/);
  assert.ok(link.includes(encodeURIComponent(`speedmoney/${ref}`)));

  store.fetch = async () => new Response(null, { status: 404 });
  assert.strictEqual(await store.read(ref, 100), null, 'not uploaded');
  store.fetch = async () => new Response(jpeg, { status: 200 });
  assert.deepStrictEqual(await store.read(ref, 100), jpeg);
  await assert.rejects(store.read(ref, 3), /FILE_TOO_LARGE/);

  await store.remove(ref);
  assert.deepStrictEqual(calls.at(-1), ['destroy', `speedmoney/${ref}`, { resource_type: 'raw', type: 'private', invalidate: true }]);
});
