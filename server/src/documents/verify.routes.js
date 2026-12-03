// Public document verification (Phase 3 M4): the QR on every document opens <VERIFY_BASE_URL>/r/<verifyId>.
//   GET /api/verify/r/:verifyId[?sha256=…]  JSON for apps and integrations
//   GET /r/:verifyId                        a small mobile-friendly page, rendered on the server (no scripts)
// No personal data either way. Rate-limited per IP; ids are 128-bit random, so they cannot be enumerated.
const express = require('express');
const { verifyLimiter } = require('../middleware/rateLimiters');
const documents = require('./document.service');
const { esc } = require('./compose');

const api = express.Router();
api.use(verifyLimiter);
api.get('/r/:verifyId', async (req, res) => res.json(await documents.verify(req.params.verifyId, req.query)));

const STATES = {
  active: ['Genuine document', 'This document was issued by SpeedMoney Plus and is valid.', '#0f766e'],
  revoked: ['Revoked', 'This document was issued by SpeedMoney Plus but has since been revoked. Do not rely on it.', '#b42318'],
  pending: ['Not issued yet', 'This document is still being prepared. Check again in a few minutes.', '#b54708'],
  failed: ['Not issued yet', 'This document is still being prepared. Check again in a few minutes.', '#b54708'],
  invalid: ['Cannot be verified', 'The record for this document failed its integrity check. Do not rely on it and contact SpeedMoney Plus support.', '#b42318'],
  missing: ['Not found', 'No SpeedMoney Plus document matches this code. Do not rely on the document you were given.', '#b42318'],
};
const date = (iso) => (iso ? new Date(iso).toLocaleString('en-IN', { timeZone: 'Asia/Kolkata', dateStyle: 'medium', timeStyle: 'short' }) : '—');

function page(v) {
  const [head, text, color] = STATES[v ? v.status : 'missing'] || STATES.invalid;
  const rows = v ? [['Document', v.title], ['Number', v.serial], ['Issued', date(v.issuedAt)], ...(v.revokedAt ? [['Revoked', date(v.revokedAt)]] : []),
    ...(v.sha256 ? [['File fingerprint (SHA-256)', v.sha256]] : [])] : [];
  return `<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="robots" content="noindex"><title>${esc(head)} · SpeedMoney Plus document check</title>
<style>body{margin:0;font-family:system-ui,Segoe UI,Roboto,Arial,sans-serif;background:#f5f7fa;color:#1f2933}
main{max-width:520px;margin:0 auto;padding:24px 16px}.brand{font-weight:800;color:#0f766e;font-size:20px;margin-bottom:16px}
.card{background:#fff;border-radius:12px;padding:20px;box-shadow:0 1px 3px rgba(0,0,0,.08)}
.badge{display:inline-block;padding:6px 12px;border-radius:999px;color:#fff;font-weight:700;background:${color}}
p{line-height:1.5}dl{margin:16px 0 0}dt{font-size:12px;color:#616e7c;margin-top:10px}dd{margin:2px 0 0;word-break:break-all}
small{display:block;margin-top:16px;color:#616e7c;line-height:1.5}</style></head>
<body><main><div class="brand">SpeedMoney Plus</div><div class="card"><span class="badge">${esc(head)}</span><p>${esc(text)}</p>
<dl>${rows.map(([k, val]) => `<dt>${esc(k)}</dt><dd>${esc(val)}</dd>`).join('')}</dl>
${v?.sha256 ? '<small>To check a PDF you were sent, compute its SHA-256 (for example <code>certutil -hashfile file.pdf SHA256</code> or <code>shasum -a 256 file.pdf</code>) and compare it with the fingerprint above. Any change to the file changes the fingerprint.</small>' : ''}
</div></main></body></html>`;
}

const pages = express.Router();
pages.use(verifyLimiter);
pages.get('/r/:verifyId', async (req, res) => {
  res.set('Cache-Control', 'no-store');
  let v = null;
  try { v = await documents.verify(req.params.verifyId); } catch (e) { if (e.status !== 404) throw e; }
  res.status(v ? 200 : 404).type('html').send(page(v));
});

module.exports = { api, pages };
