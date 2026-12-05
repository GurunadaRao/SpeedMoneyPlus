// Signed, expiring links to THIS server for file transfer, and the routes that serve them:
//   PUT /files/upload/:ref   the customer's KYC upload; the bytes go to the configured file store (Cloudinary in
//                            production: the API secret never leaves the server, and nothing reaches storage unsigned)
//   GET /files/:kind/:ref    local device testing only: downloads from the in-memory stores (kind = file | doc)
// A link is bound to one object, one HTTP method and an expiry (HMAC). Needs PUBLIC_URL (or DEV_PUBLIC_URL outside
// production) — the base address phones use to reach this server.
const crypto = require('node:crypto');
const express = require('express');
const config = require('../config');

// FILE_LINK_SECRET is required in production (several instances must accept each other's links); locally a random
// per-process key is enough — links then die with the process, like the memory stores themselves.
const key = config.fileLinkSecret ? Buffer.from(config.fileLinkSecret) : crypto.randomBytes(32);
const sign = (kind, method, ref, exp) => crypto.createHmac('sha256', key).update(`${kind}\n${method}\n${ref}\n${exp}`).digest('hex');

const enabled = () => Boolean(config.publicUrl);

/** A signed link for `kind` (upload | file | doc) `ref`, valid `ttlSec` seconds, for one HTTP method. */
function url(kind, ref, method, ttlSec) {
  const exp = Math.floor(Date.now() / 1000) + ttlSec;
  return `${config.publicUrl}/files/${kind}/${encodeURIComponent(ref)}?m=${method}&exp=${exp}&sig=${sign(kind, method, ref, exp)}`;
}

function valid(kind, ref, method, q) {
  const exp = Number(q.exp);
  if (q.m !== method || !Number.isInteger(exp) || exp < Date.now() / 1000 || typeof q.sig !== 'string') return false;
  const want = Buffer.from(sign(kind, method, ref, exp), 'hex');
  const got = Buffer.from(q.sig, 'hex');
  return got.length === want.length && crypto.timingSafeEqual(got, want);
}

function sniff(buf) {
  if (buf.subarray(0, 4).toString('latin1') === '%PDF') return 'application/pdf';
  if (buf[0] === 0xff && buf[1] === 0xd8) return 'image/jpeg';
  if (buf.subarray(1, 4).toString('latin1') === 'PNG') return 'image/png';
  if (buf.subarray(8, 12).toString('latin1') === 'WEBP') return 'image/webp';
  return 'application/octet-stream';
}

const fileStore = () => require('../loans/filestore').getFileStore(); // lazy: the stores require this module back
const memoryReaders = {
  file: () => fileStore().files, // MemoryFileStore only
  doc: () => require('../documents/store').getDocStore().files, // MemoryDocStore only
};

const router = express.Router();

router.put('/upload/:ref', express.raw({ type: '*/*', limit: config.policy.maxUploadBytes }), async (req, res, next) => {
  try {
    if (!valid('upload', req.params.ref, 'PUT', req.query)) return res.status(403).end();
    if (!Buffer.isBuffer(req.body) || !req.body.length) return res.status(400).end();
    await fileStore().put(req.params.ref, req.body);
    return res.status(200).end();
  } catch (e) {
    return next(e);
  }
});

// A generated document (any doc store) under its readable file name, e.g. Priya_Sharma_e-sign.pdf.
router.get('/gdoc/:docId', async (req, res, next) => {
  try {
    if (!valid('gdoc', req.params.docId, 'GET', req.query)) return res.status(403).end();
    const file = await require('../documents/document.service').serveFile(req.params.docId);
    if (!file) return res.status(404).end();
    return res.set({ 'Cache-Control': 'no-store', 'Content-Disposition': `attachment; filename="${file.name}"` }).type('application/pdf').send(file.buf);
  } catch (e) {
    return next(e);
  }
});

router.get('/:kind/:ref', (req, res) => {
  const { kind, ref } = req.params;
  if (!Object.hasOwn(memoryReaders, kind) || !valid(kind, ref, 'GET', req.query)) return res.status(403).end();
  const buf = memoryReaders[kind]()?.get(ref);
  if (!buf) return res.status(404).end();
  return res.set('Cache-Control', 'no-store').type(sniff(buf)).send(buf);
});

module.exports = { enabled, url, valid, router };
