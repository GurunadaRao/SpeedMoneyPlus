// Object storage for uploaded documents, behind a small interface so the vendor is a config choice:
//   signUpload({ fileRef, mime, maxBytes }) → { url, method, headers }   where the client PUTs the file (storage, or
//                                                                        this server's relay for Cloudinary)
//   read(fileRef, maxBytes)                 → Buffer | null             the server inspects what was uploaded
//   signedReadUrl(fileRef, ttlSec)          → short-lived URL (admins only, audited)
//   remove(fileRef)                         → void                      idempotent
// Objects are private; nothing is ever served from a public URL. `memory` is for tests/dev and refused in production.
const crypto = require('node:crypto');
const config = require('../config');
const { AppError } = require('../errors');

const links = () => require('../files/links'); // lazy: links requires this module back

class MemoryFileStore {
  constructor() { this.files = new Map(); }
  async signUpload({ fileRef, mime }) {
    const url = links().enabled() ? links().url('upload', fileRef, 'PUT', config.policy.uploadUrlTtlSec) : `memory://${fileRef}`;
    return { url, method: 'PUT', headers: { 'Content-Type': mime } };
  }
  async put(fileRef, buffer) { this.files.set(fileRef, Buffer.from(buffer)); } // stands in for the client's upload
  async read(fileRef, maxBytes) {
    const b = this.files.get(fileRef);
    if (!b) return null;
    if (b.length > maxBytes) throw new AppError(422, 'FILE_TOO_LARGE');
    return Buffer.from(b);
  }
  async signedReadUrl(fileRef, ttlSec) {
    if (links().enabled()) return links().url('file', fileRef, 'GET', ttlSec);
    return `memory://${fileRef}?sig=${crypto.randomBytes(8).toString('hex')}`;
  }
  async remove(fileRef) { this.files.delete(fileRef); }
}

// Firebase Storage / Google Cloud Storage. Needs FIREBASE_STORAGE_BUCKET and a service account allowed to sign URLs.
class FirebaseFileStore {
  constructor(bucketName) { this.bucketName = bucketName; }
  get bucket() { return require('../config/firebase').storage().bucket(this.bucketName); }
  async signUpload({ fileRef, mime, maxBytes }) {
    const [url] = await this.bucket.file(fileRef).getSignedUrl({
      version: 'v4', action: 'write', expires: Date.now() + config.policy.uploadUrlTtlSec * 1000, contentType: mime,
      extensionHeaders: { 'x-goog-content-length-range': `1,${maxBytes}` }, // storage itself refuses oversized uploads
    });
    return { url, method: 'PUT', headers: { 'Content-Type': mime, 'x-goog-content-length-range': `1,${maxBytes}` } };
  }
  async read(fileRef, maxBytes) {
    const file = this.bucket.file(fileRef);
    const [exists] = await file.exists();
    if (!exists) return null;
    const [meta] = await file.getMetadata();
    if (Number(meta.size) > maxBytes) throw new AppError(422, 'FILE_TOO_LARGE');
    const [buf] = await file.download();
    return buf;
  }
  async signedReadUrl(fileRef, ttlSec) {
    const [url] = await this.bucket.file(fileRef).getSignedUrl({ version: 'v4', action: 'read', expires: Date.now() + ttlSec * 1000 });
    return url;
  }
  async remove(fileRef) { await this.bucket.file(fileRef).delete({ ignoreNotFound: true }); }
}

// Cloudinary, private "raw" delivery: every file is reachable only through a signed, expiring download URL. Stored at
// speedmoney/<fileRef>, i.e. speedmoney/kyc/<aadhaar|pan|selfies|signatures|assets>/<uid>_<loanId>_<kind>_<time>_<rand>
// (see kyc.service). The client uploads to this server (links.js relay), which uploads here — the API secret stays
// on the server and an object is never replaced once written (a signed link cannot swap a file after it was checked).
class CloudinaryFileStore {
  constructor(url, root = 'speedmoney') {
    this.sdk = require('cloudinary').v2;
    const u = new URL(url); // cloudinary://key:secret@cloud
    this.sdk.config({ cloud_name: u.hostname, api_key: decodeURIComponent(u.username), api_secret: decodeURIComponent(u.password), secure: true });
    this.root = root;
  }
  publicId(fileRef) { return `${this.root}/${fileRef}`; }
  async signUpload({ fileRef, mime }) {
    return { url: links().url('upload', fileRef, 'PUT', config.policy.uploadUrlTtlSec), method: 'PUT', headers: { 'Content-Type': mime } };
  }
  put(fileRef, buffer) {
    return new Promise((resolve, reject) => {
      const up = this.sdk.uploader.upload_stream(
        { resource_type: 'raw', type: 'private', public_id: this.publicId(fileRef), overwrite: false },
        (err, res) => (err ? reject(err) : resolve(res)),
      );
      up.end(buffer);
    });
  }
  link(fileRef, ttlSec) {
    return this.sdk.utils.private_download_url(this.publicId(fileRef), '', { resource_type: 'raw', type: 'private', expires_at: Math.floor(Date.now() / 1000) + ttlSec });
  }
  async read(fileRef, maxBytes) {
    const res = await (this.fetch ?? fetch)(this.link(fileRef, 60), { signal: AbortSignal.timeout(20_000) });
    if (res.status === 404) return null;
    if (!res.ok) throw new Error(`cloudinary read failed: ${res.status}`);
    if (Number(res.headers.get('content-length')) > maxBytes) throw new AppError(422, 'FILE_TOO_LARGE');
    const buf = Buffer.from(await res.arrayBuffer());
    if (buf.length > maxBytes) throw new AppError(422, 'FILE_TOO_LARGE');
    return buf;
  }
  async signedReadUrl(fileRef, ttlSec) { return this.link(fileRef, ttlSec); }
  async remove(fileRef) { await this.sdk.uploader.destroy(this.publicId(fileRef), { resource_type: 'raw', type: 'private', invalidate: true }); }
}

function create() {
  if (config.fileStore === 'firebase') return new FirebaseFileStore(config.storageBucket);
  if (config.fileStore === 'cloudinary') return new CloudinaryFileStore(config.cloudinaryUrl);
  return new MemoryFileStore();
}

let store;
const getFileStore = () => (store ||= create());
const setFileStore = (s) => { store = s; }; // tests

module.exports = { getFileStore, setFileStore, MemoryFileStore, FirebaseFileStore, CloudinaryFileStore };
