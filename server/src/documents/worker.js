// Document worker (decision D-I): a SEPARATE process, so headless Chrome never takes memory or CPU from API requests.
//   npm run worker            (node --env-file-if-exists=.env src/documents/worker.js)
// Each pass claims queued documents with a lease (so two workers, or a crashed one, never double-render), renders the
// PDF, hashes and signs it, stores it privately and marks the record active. Failures retry with backoff; after
// config.documents.maxAttempts the record is `failed` and admins are alerted (they can retry it from the console).
const { db } = require('../config/firebase');
const config = require('../config');
const { audit } = require('../lib/audit');
const { notifyAdmins } = require('../lib/notify');
const { loadFields, compose } = require('./compose');
const { sha256, sign } = require('./signing');
const { getDocStore } = require('./store');
const { getRenderer } = require('./renderer');
const { fileName } = require('./document.service');

const LEASE_MS = 2 * 60e3;
const col = () => db().collection('documents');

// Takes the document if it is still due and nobody else holds it. Returns its data, or null.
async function claim(ref, now) {
  return db().runTransaction(async (tx) => {
    const d = (await tx.get(ref)).data();
    const due = d && ((d.status === 'pending' && d.nextAttemptAt.toMillis() <= now.getTime()) || (d.status === 'rendering' && d.leaseUntil.toMillis() < now.getTime()));
    if (!due) return null;
    tx.update(ref, { status: 'rendering', leaseUntil: new Date(now.getTime() + LEASE_MS), attempts: (d.attempts || 0) + 1 });
    return { ...d, attempts: (d.attempts || 0) + 1 };
  });
}

async function renderOne(ref, d) {
  const printed = await loadFields(d);
  const { html, headerHtml, footerHtml, contentHash } = await compose(d, printed);
  const pdf = await getRenderer().renderPdf({ html, headerHtml, footerHtml });
  const hash = sha256(pdf);
  // <loanId>/<id>_<type>_<docId>.pdf: the readable name, plus the document id so a re-issued certificate never collides.
  const { storageId } = await getDocStore().put(`${d.loanId}/${fileName(d).replace(/\.pdf$/, '')}_${d.docId}.pdf`, pdf);
  const signature = sign({ ...d, contentHash, sha256: hash });
  const now = new Date();
  await db().runTransaction(async (tx) => {
    const cur = (await tx.get(ref)).data();
    // Revoked while rendering: keep the file (records) but stay revoked.
    tx.update(ref, {
      status: cur.status === 'revoked' ? 'revoked' : 'active', contentHash, sha256: hash, signature, storageId, sizeBytes: pdf.length,
      generatedAt: now, leaseUntil: null, lastError: null,
    });
    audit(tx, { type: 'document_generated', uid: 'document-worker', meta: { docId: d.docId, loanId: d.loanId, docType: d.type, sha256: hash } });
  });
}

async function fail(ref, d, err, now) {
  const final = d.attempts >= config.documents.maxAttempts;
  const lastError = String(err?.message || err).slice(0, 300);
  await db().runTransaction(async (tx) => {
    const cur = (await tx.get(ref)).data();
    if (cur.status !== 'rendering') return; // revoked meanwhile: leave it
    if (final) {
      tx.update(ref, { status: 'failed', leaseUntil: null, lastError });
      notifyAdmins(tx, { type: 'document_failed', requestId: d.loanId, title: 'Document could not be generated', body: 'A loan document failed to generate. Retry it from the loan page.' });
    } else {
      // backoff: 30s, 1m, 2m, 4m …
      tx.update(ref, { status: 'pending', leaseUntil: null, lastError, nextAttemptAt: new Date(now.getTime() + 30e3 * 2 ** (d.attempts - 1)) });
    }
  });
}

// One pass: up to `limit` due documents (optionally of one loan). Returns how many were rendered.
async function processOnce({ now = new Date(), limit = 10, loanId } = {}) {
  const base = loanId ? col().where('loanId', '==', loanId) : col();
  const [pending, stale] = await Promise.all([
    base.where('status', '==', 'pending').where('nextAttemptAt', '<=', now).orderBy('nextAttemptAt').limit(limit).get(),
    base.where('status', '==', 'rendering').where('leaseUntil', '<', now).limit(limit).get(),
  ]);
  let done = 0;
  for (const snap of [...pending.docs, ...stale.docs].slice(0, limit)) {
    const d = await claim(snap.ref, now);
    if (!d) continue;
    try {
      await renderOne(snap.ref, d);
      done += 1;
    } catch (e) {
      console.error(`[documents] ${d.docId} attempt ${d.attempts} failed:`, e.message);
      await fail(snap.ref, d, e, new Date());
    }
  }
  return done;
}

async function main() {
  console.log(`[documents] worker started (store: ${config.documents.store})`);
  let stopping = false;
  const stop = async () => { stopping = true; await getRenderer().close(); process.exit(0); };
  process.on('SIGTERM', stop);
  process.on('SIGINT', stop);
  while (!stopping) {
    try {
      const n = await processOnce();
      if (n) console.log(`[documents] rendered ${n}`);
      if (n) continue; // more may be waiting
    } catch (e) {
      console.error('[documents] pass failed', e);
    }
    await new Promise((r) => setTimeout(r, 5000));
  }
}

if (require.main === module) main();

module.exports = { processOnce, main };
