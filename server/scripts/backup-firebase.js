// Read-only backup of the LIVE Firebase project to a local folder (never writes to the cloud).
//   node scripts/backup-firebase.js --inventory      counts only (collections, docs, users, storage files)
//   node scripts/backup-firebase.js [--no-files]     full backup to <repo>/backups/firebase/<UTC stamp>/
// Output: firestore/<collection>.jsonl (one line per doc, subcollections included, typed values tagged),
// auth/users.json (password hashes stripped), rules/*.rules (deployed), storage/ (files + manifest), manifest.json.
// The output holds customer PII: <repo>/backups/ is git-ignored. Credential: FIREBASE_SERVICE_ACCOUNT_PATH or
// server/serviceAccountKey.json.
const fs = require('node:fs');
const path = require('node:path');

// Always the cloud: never let a stray emulator variable redirect the backup.
for (const k of ['FIRESTORE_EMULATOR_HOST', 'FIREBASE_AUTH_EMULATOR_HOST', 'FIREBASE_STORAGE_EMULATOR_HOST']) delete process.env[k];

const { initializeApp, cert } = require('firebase-admin/app');
const { getFirestore, Timestamp, GeoPoint, DocumentReference } = require('firebase-admin/firestore');
const { getAuth } = require('firebase-admin/auth');
const { getStorage } = require('firebase-admin/storage');
const { getSecurityRules } = require('firebase-admin/security-rules');

const args = new Set(process.argv.slice(2));
const inventoryOnly = args.has('--inventory');
const skipFiles = args.has('--no-files');

const keyPath = path.resolve(__dirname, '..', process.env.FIREBASE_SERVICE_ACCOUNT_PATH || 'serviceAccountKey.json');
const key = require(keyPath);
const projectId = key.project_id;
const bucketName = process.env.FIREBASE_STORAGE_BUCKET || `${projectId}.firebasestorage.app`;
initializeApp({ credential: cert(key), projectId, storageBucket: bucketName });
const db = getFirestore();

// Typed Firestore values -> tagged JSON so a restore can rebuild them exactly.
function encode(v) {
  if (v === null || typeof v !== 'object') return v;
  if (v instanceof Timestamp) return { __type: 'timestamp', value: v.toDate().toISOString(), seconds: v.seconds, nanoseconds: v.nanoseconds };
  if (v instanceof GeoPoint) return { __type: 'geopoint', latitude: v.latitude, longitude: v.longitude };
  if (v instanceof DocumentReference) return { __type: 'reference', path: v.path };
  if (Buffer.isBuffer(v) || v instanceof Uint8Array) return { __type: 'bytes', base64: Buffer.from(v).toString('base64') };
  if (Array.isArray(v)) return v.map(encode);
  if (typeof v.toArray === 'function' && v.constructor?.name === 'VectorValue') return { __type: 'vector', values: v.toArray() };
  return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, encode(x)]));
}

// Walks a collection and all nested subcollections. listDocuments() also returns "missing" parents that only
// exist because they hold subcollections, so nothing under them is skipped.
async function walkCollection(col, onDoc) {
  const refs = await col.listDocuments();
  for (let i = 0; i < refs.length; i += 300) {
    const chunk = refs.slice(i, i + 300);
    const snaps = await db.getAll(...chunk);
    for (const s of snaps) if (s.exists) await onDoc(s);
    // One listCollections RPC per doc is the slow part: run them 50 at a time.
    for (let j = 0; j < chunk.length; j += 50) {
      const subs = await Promise.all(chunk.slice(j, j + 50).map((r) => r.listCollections()));
      for (const sub of subs.flat()) await walkCollection(sub, onDoc);
    }
  }
}

async function main() {
  const stamp = new Date().toISOString().replace(/[:.]/g, '-');
  const out = path.resolve(__dirname, '../../backups/firebase', stamp);
  const manifest = { projectId, startedAt: new Date().toISOString(), firestore: {}, auth: {}, rules: {}, storage: {} };
  const write = (rel, data) => {
    const f = path.join(out, rel);
    fs.mkdirSync(path.dirname(f), { recursive: true });
    fs.writeFileSync(f, data);
  };

  // Firestore
  const cols = await db.listCollections();
  for (const col of cols) {
    const counts = {};
    const lines = [];
    await walkCollection(col, async (s) => {
      const group = s.ref.parent.path.split('/').filter((_, i) => i % 2 === 0).join('/*/'); // users/*/notifications
      counts[group] = (counts[group] || 0) + 1;
      if (!inventoryOnly) lines.push(JSON.stringify({ path: s.ref.path, data: encode(s.data()) }));
    });
    manifest.firestore[col.id] = counts;
    if (!inventoryOnly) write(`firestore/${col.id}.jsonl`, lines.join('\n') + (lines.length ? '\n' : ''));
    console.log(`firestore ${col.id}: ${JSON.stringify(counts)}`);
  }

  // Auth (password hash and salt removed: a restore then needs password resets, but no hashes sit on disk)
  const users = [];
  let pageToken;
  do {
    const page = await getAuth().listUsers(1000, pageToken);
    for (const u of page.users) {
      const { passwordHash, passwordSalt, ...rest } = u.toJSON();
      users.push(rest);
    }
    pageToken = page.pageToken;
  } while (pageToken);
  const byRole = {};
  for (const u of users) { const r = u.customClaims?.role || '(no role)'; byRole[r] = (byRole[r] || 0) + 1; }
  manifest.auth = { users: users.length, byRole };
  if (!inventoryOnly) write('auth/users.json', JSON.stringify(users, null, 2));
  console.log(`auth users: ${users.length} ${JSON.stringify(byRole)}`);

  // Deployed security rules
  for (const [name, get] of [['firestore', () => getSecurityRules().getFirestoreRuleset()], ['storage', () => getSecurityRules().getStorageRuleset(bucketName)]]) {
    try {
      const rs = await get();
      manifest.rules[name] = { ruleset: rs.name, createdAt: rs.createTime };
      if (!inventoryOnly) rs.source.forEach((src) => write(`rules/${name}-${path.basename(src.name)}`, src.content));
      console.log(`rules ${name}: ${rs.name} (${rs.createTime})`);
    } catch (e) {
      manifest.rules[name] = { error: e.code || e.message };
      console.log(`rules ${name}: not available (${e.code || e.message})`);
    }
  }

  // Storage bucket
  try {
    const [files] = await getStorage().bucket().getFiles();
    const list = files.map((f) => ({ name: f.name, size: Number(f.metadata.size), contentType: f.metadata.contentType, updated: f.metadata.updated, md5Hash: f.metadata.md5Hash }));
    manifest.storage = { bucket: bucketName, files: list.length, bytes: list.reduce((a, f) => a + f.size, 0), downloaded: !inventoryOnly && !skipFiles };
    if (!inventoryOnly) {
      write('storage/manifest.json', JSON.stringify(list, null, 2));
      if (!skipFiles) for (const f of files) {
        if (f.name.endsWith('/')) continue;
        const dest = path.join(out, 'storage/files', f.name);
        fs.mkdirSync(path.dirname(dest), { recursive: true });
        await f.download({ destination: dest });
      }
    }
    console.log(`storage ${bucketName}: ${list.length} files, ${manifest.storage.bytes} bytes`);
  } catch (e) {
    manifest.storage = { bucket: bucketName, error: e.code || e.message };
    console.log(`storage ${bucketName}: not available (${e.code || e.message})`);
  }

  manifest.finishedAt = new Date().toISOString();
  if (!inventoryOnly) { write('manifest.json', JSON.stringify(manifest, null, 2)); console.log(`backup written to ${out}`); }
}

main().then(() => process.exit(0), (e) => { console.error('backup failed:', e.code || '', e.message); process.exit(1); });
