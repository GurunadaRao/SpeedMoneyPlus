// Bank-statement reconciliation (C10–C12): import the bank's CSV and match it against what the system recorded.
//   credits → recorded payments (bank_transfer / upi / cash_deposit) by reference (UTR) and amount
//   debits  → loan payouts and top-ups by UTR (utr_index)
//   bank_imports/{imp_…}                = { impId, label, fileHash, from, to, counts{…}, creditPaise, debitPaise, skipped, createdBy, createdAt }
//   bank_imports/{impId}/lines/{n}      = { n, date, description, utr, creditPaise, debitPaise, status, paymentId, loanId, expectedPaise, note, resolvedBy }
//   status: matched | amount_mismatch | unmatched | duplicate (seen in an earlier import) | linked | ignored (staff decision)
//   bank_import_hashes/{hash}           the same file cannot be imported twice;  bank_line_index/{fp}  the same line cannot count twice
//   bank_matches/{paymentId}            a recorded payment the bank statement has confirmed
// Payments the statement should show but does not are listed as `missingInStatement`. Nothing here changes a loan or a payment.
const crypto = require('node:crypto');
const { z } = require('zod');
const { db, FieldValue } = require('../config/firebase');
const { AppError } = require('../errors');
const { audit } = require('../lib/audit');
const { dto } = require('../security/dto');
const { parseStatement } = require('./bankStatement');
const { ID, newId } = require('../loans/common');

const BANK_CHANNELS = ['bank_transfer', 'upi', 'cash_deposit'];
const STATUSES = ['matched', 'amount_mismatch', 'unmatched', 'duplicate', 'linked', 'ignored'];
const sha = (s) => crypto.createHash('sha256').update(s).digest('hex');
const imports = () => db().collection('bank_imports');
const linesOf = (impId) => db().collection(`bank_imports/${impId}/lines`);
const chunk = (xs, n) => Array.from({ length: Math.ceil(xs.length / n) }, (_, i) => xs.slice(i * n, i * n + n));
const istStart = (iso) => new Date(`${iso}T00:00:00+05:30`);
const addDays = (iso, d) => new Date(Date.parse(`${iso}T00:00:00Z`) + d * 864e5).toISOString().slice(0, 10);

const lineView = dto({ n: true, date: true, description: true, utr: true, creditPaise: true, debitPaise: true, status: true, paymentId: true, loanId: true, expectedPaise: true, note: true, resolvedBy: true });
const importView = dto({ impId: true, label: true, from: true, to: true, counts: Object.fromEntries(STATUSES.map((s) => [s, true])), creditPaise: true, debitPaise: true, skipped: true, createdBy: true, createdAt: true });
const paymentView = dto({ paymentId: true, loanId: true, amountPaise: true, channel: true, reference: true, createdAt: true });

// Recorded bank-side payments inside the statement's dates (a few days of slack either side for posting delays).
async function bankPayments(from, to, slackDays = 0) {
  const snap = await db().collection('loan_payments').where('createdAt', '>=', istStart(addDays(from, -slackDays))).where('createdAt', '<', istStart(addDays(to, 1 + slackDays))).limit(5000).get(); // ponytail: 5,000 payments per statement window
  return snap.docs.map((d) => d.data()).filter((p) => BANK_CHANNELS.includes(p.channel));
}

async function getAllIn(refs) {
  const out = [];
  for (const part of chunk(refs, 300)) out.push(...(await db().getAll(...part)));
  return out;
}

// What the statement lines can be matched against.
async function contextFor(lines) {
  const dates = lines.map((l) => l.date).sort();
  const byRef = new Map();
  if (lines.some((l) => l.creditPaise)) for (const p of await bankPayments(dates[0], dates.at(-1), 5)) byRef.set(String(p.reference).toUpperCase(), p);
  const tokens = [...new Set(lines.filter((l) => l.debitPaise).flatMap((l) => l.tokens))];
  const utrDocs = (await getAllIn(tokens.map((t) => db().doc(`utr_index/${t}`)))).filter((s) => s.exists);
  const loanDocs = await getAllIn(utrDocs.map((s) => db().doc(`loans/${s.data().loanId}`)));
  const utr = new Map(utrDocs.map((s, i) => {
    const loan = loanDocs[i].data();
    return [s.id, { loanId: s.data().loanId, expectedPaise: loan?.disbursement?.utr === s.id ? loan.disbursement.amountPaise : undefined }];
  }));
  return { byRef, utr };
}

// Pure.
function classify(line, ctx) {
  if (line.creditPaise) {
    for (const t of line.tokens) {
      const p = ctx.byRef.get(t);
      if (p) return p.amountPaise === line.creditPaise ? { status: 'matched', paymentId: p.paymentId, loanId: p.loanId } : { status: 'amount_mismatch', paymentId: p.paymentId, loanId: p.loanId, expectedPaise: p.amountPaise };
    }
    return { status: 'unmatched' };
  }
  for (const t of line.tokens) {
    const u = ctx.utr.get(t);
    if (u) return u.expectedPaise !== undefined && u.expectedPaise !== line.debitPaise ? { status: 'amount_mismatch', loanId: u.loanId, expectedPaise: u.expectedPaise } : { status: 'matched', loanId: u.loanId };
  }
  return { status: 'unmatched' };
}

const lineFp = (label, l) => sha(`${label}|${l.date}|${l.utr}|${l.creditPaise}|${l.debitPaise}|${l.description}`);

async function recount(impId) {
  const counts = Object.fromEntries(STATUSES.map((s) => [s, 0]));
  for (const d of (await linesOf(impId).select('status').get()).docs) counts[d.data().status] += 1;
  await imports().doc(impId).update({ counts });
  return counts;
}

async function missingInStatement(imp) {
  const payments = await bankPayments(imp.from, imp.to);
  const seen = await getAllIn(payments.map((p) => db().doc(`bank_matches/${p.paymentId}`)));
  return payments.filter((_p, i) => !seen[i].exists).slice(0, 200).map(paymentView);
}

const labelSchema = z.string().trim().regex(/^[A-Za-z0-9 _.-]{2,60}$/);

async function importStatement(adminId, text, rawLabel) {
  const label = labelSchema.parse(rawLabel ?? 'bank');
  if (typeof text !== 'string' || !text.trim()) throw new AppError(400, 'EMPTY_BODY');
  const { lines, skipped } = parseStatement(text);
  const fileHash = sha(`${label}\n${text}`);
  try {
    await db().doc(`bank_import_hashes/${fileHash}`).create({ at: new Date() });
  } catch (e) {
    if (e.code === 6) throw new AppError(409, 'DUPLICATE_IMPORT');
    throw e;
  }
  const fps = lines.map((l) => lineFp(label, l));
  const seen = await getAllIn(fps.map((fp) => db().doc(`bank_line_index/${fp}`)));
  const fresh = lines.filter((_l, i) => !seen[i].exists);
  const ctx = await contextFor(fresh);

  const impId = newId('imp');
  const now = new Date();
  const dates = lines.map((l) => l.date).sort();
  const results = lines.map((l, i) => (seen[i].exists ? { status: 'duplicate' } : classify(l, ctx)));
  const counts = Object.fromEntries(STATUSES.map((s) => [s, results.filter((r) => r.status === s).length]));
  await imports().doc(impId).set({
    impId, label, fileHash, from: dates[0], to: dates.at(-1), counts, skipped,
    creditPaise: lines.reduce((s, l) => s + l.creditPaise, 0), debitPaise: lines.reduce((s, l) => s + l.debitPaise, 0), createdBy: adminId, createdAt: now,
  });
  for (const part of chunk(lines.map((l, i) => [l, results[i], fps[i]]), 150)) {
    const batch = db().batch();
    for (const [l, r, fp] of part) {
      const { tokens: _t, ...rest } = l;
      batch.set(linesOf(impId).doc(String(l.n)), { ...rest, ...r });
      if (r.status !== 'duplicate') batch.set(db().doc(`bank_line_index/${fp}`), { impId, n: l.n });
      if (r.status === 'matched' && r.paymentId) batch.set(db().doc(`bank_matches/${r.paymentId}`), { impId, n: l.n, at: now });
    }
    await batch.commit();
  }
  await db().runTransaction(async (tx) => { audit(tx, { type: 'bank_statement_imported', uid: adminId, meta: { impId, label, lines: lines.length, counts } }); });
  const imp = (await imports().doc(impId).get()).data();
  return { ...importView(imp), missingInStatement: await missingInStatement(imp) };
}

async function list() {
  return { imports: (await imports().orderBy('createdAt', 'desc').limit(100).get()).docs.map((d) => importView(d.data())) };
}

const impParam = (id) => { if (typeof id !== 'string' || !ID('imp').test(id)) throw new AppError(404, 'NOT_FOUND'); return id; };

async function get(impId, query) {
  impParam(impId);
  const q = z.object({ status: z.enum(STATUSES).optional() }).strict().parse(query ?? {});
  const snap = await imports().doc(impId).get();
  if (!snap.exists) throw new AppError(404, 'NOT_FOUND');
  let ref = linesOf(impId);
  ref = q.status ? ref.where('status', '==', q.status).limit(1000) : ref.orderBy('n', 'asc').limit(1000);
  const lines = (await ref.get()).docs.map((d) => d.data()).sort((a, b) => a.n - b.n); // ponytail: first 1,000 lines of a view
  return { import: importView(snap.data()), lines: lines.map(lineView), missingInStatement: await missingInStatement(snap.data()) };
}

const resolveSchema = z.discriminatedUnion('action', [
  z.object({ action: z.literal('link'), paymentId: z.string().regex(ID('pay')) }).strict(),
  z.object({ action: z.literal('ignore'), note: z.string().trim().min(5).max(300) }).strict(),
]);

async function resolve(adminId, impId, n, raw) {
  impParam(impId);
  if (!/^[1-9]\d{0,4}$/.test(String(n))) throw new AppError(404, 'NOT_FOUND');
  const b = resolveSchema.parse(raw);
  const out = await db().runTransaction(async (tx) => {
    const lineRef = linesOf(impId).doc(String(n));
    const payRef = b.action === 'link' ? db().doc(`loan_payments/${b.paymentId}`) : null;
    const matchRef = b.action === 'link' ? db().doc(`bank_matches/${b.paymentId}`) : null;
    const [ls, ps, ms] = await Promise.all([tx.get(lineRef), payRef ? tx.get(payRef) : null, matchRef ? tx.get(matchRef) : null]);
    if (!ls.exists) throw new AppError(404, 'NOT_FOUND');
    const line = ls.data();
    if (!['unmatched', 'amount_mismatch'].includes(line.status)) throw new AppError(409, 'ALREADY_RESOLVED');
    const now = new Date();
    if (b.action === 'ignore') {
      tx.update(lineRef, { status: 'ignored', note: b.note, resolvedBy: adminId, resolvedAt: now });
    } else {
      if (!line.creditPaise) throw new AppError(422, 'ONLY_CREDITS_CAN_BE_LINKED');
      if (!ps.exists || !BANK_CHANNELS.includes(ps.data().channel)) throw new AppError(404, 'NOT_FOUND');
      if (ps.data().amountPaise !== line.creditPaise) throw new AppError(422, 'AMOUNT_MISMATCH');
      if (ms.exists) throw new AppError(409, 'PAYMENT_ALREADY_MATCHED');
      tx.update(lineRef, { status: 'linked', paymentId: b.paymentId, loanId: ps.data().loanId, resolvedBy: adminId, resolvedAt: now });
      tx.set(matchRef, { impId, n: Number(n), at: now });
    }
    audit(tx, { type: 'bank_line_resolved', uid: adminId, meta: { impId, n: Number(n), action: b.action } });
    return { n: Number(n), status: b.action === 'link' ? 'linked' : 'ignored' };
  });
  await recount(impId);
  return out;
}

// After staff record the payments the bank shows, run the open credit lines through the matcher again.
async function rematch(adminId, impId) {
  impParam(impId);
  const snap = await imports().doc(impId).get();
  if (!snap.exists) throw new AppError(404, 'NOT_FOUND');
  const open = (await linesOf(impId).where('status', 'in', ['unmatched', 'amount_mismatch']).limit(2000).get()).docs;
  const lines = open.map((d) => ({ ...d.data(), tokens: require('./bankStatement').tokensOf(d.data().utr, d.data().description) }));
  const ctx = await contextFor(lines);
  let changed = 0;
  const now = new Date();
  for (const [i, l] of lines.entries()) {
    const r = classify(l, ctx);
    if (r.status === l.status && r.paymentId === l.paymentId) continue;
    const batch = db().batch();
    batch.update(open[i].ref, { status: r.status, paymentId: r.paymentId ?? FieldValue.delete(), loanId: r.loanId ?? FieldValue.delete(), expectedPaise: r.expectedPaise ?? FieldValue.delete() });
    if (r.status === 'matched' && r.paymentId) batch.set(db().doc(`bank_matches/${r.paymentId}`), { impId, n: l.n, at: now });
    await batch.commit();
    changed += 1;
  }
  await db().runTransaction(async (tx) => { audit(tx, { type: 'bank_statement_rematched', uid: adminId, meta: { impId, changed } }); });
  const counts = await recount(impId);
  return { changed, counts };
}

module.exports = { classify, importStatement, list, get, resolve, rematch, BANK_CHANNELS };
