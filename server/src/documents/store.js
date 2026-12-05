// Where generated PDFs live (decision D-B: Cloudinary), behind a small interface:
//   put(key, pdfBuffer)        → { storageId }   private upload; nothing is publicly reachable
//   signedUrl(storageId, ttl)  → short-lived download URL
// `memory` is for tests/dev and refused in production (config). Documents are kept permanently (D-D): no delete.
const config = require('../config');

class MemoryDocStore {
  constructor() { this.files = new Map(); }
  async put(key, buf) { this.files.set(key, Buffer.from(buf)); return { storageId: key }; }
  async signedUrl(storageId, ttlSec) {
    const links = require('../files/links'); // local device testing: a real http link instead of memory://
    if (links.enabled()) return links.url('doc', storageId, 'GET', ttlSec);
    return `memory://${storageId}?expires=${Math.floor(Date.now() / 1000) + ttlSec}`;
  }
  get(storageId) { return this.files.get(storageId); } // tests
  async read(storageId) { return this.files.get(storageId) ?? null; }
}

// Cloudinary "raw" + "private" delivery: the file is only reachable through a signed, expiring download URL.
class CloudinaryDocStore {
  constructor(url) {
    this.sdk = require('cloudinary').v2;
    const u = new URL(url); // cloudinary://key:secret@cloud
    this.sdk.config({ cloud_name: u.hostname, api_key: decodeURIComponent(u.username), api_secret: decodeURIComponent(u.password), secure: true });
  }
  put(key, buf) {
    return new Promise((resolve, reject) => {
      const up = this.sdk.uploader.upload_stream(
        { resource_type: 'raw', type: 'private', public_id: `speedmoney/documents/${key}`, overwrite: false },
        (err, res) => (err ? reject(err) : resolve({ storageId: res.public_id })),
      );
      up.end(buf);
    });
  }
  async signedUrl(storageId, ttlSec) {
    return this.sdk.utils.private_download_url(storageId, '', { resource_type: 'raw', type: 'private', attachment: true, expires_at: Math.floor(Date.now() / 1000) + ttlSec });
  }
  // The bytes, for serving through this server under a readable file name (Cloudinary can't rename a private download).
  async read(storageId) {
    const r = await fetch(await this.signedUrl(storageId, 60), { signal: AbortSignal.timeout(20_000) });
    if (r.status === 404) return null;
    if (!r.ok) throw new Error(`document store read failed: ${r.status}`);
    return Buffer.from(await r.arrayBuffer());
  }
}

let store;
const getDocStore = () => (store ||= config.documents.store === 'cloudinary' ? new CloudinaryDocStore(config.documents.cloudinaryUrl) : new MemoryDocStore());
const setDocStore = (s) => { store = s; }; // tests

module.exports = { getDocStore, setDocStore, MemoryDocStore, CloudinaryDocStore };
