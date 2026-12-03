// Pure parser for a bank-statement CSV (any bank: columns are found by name, not position). No I/O.
// Needs a date column and a credit and/or debit column; a narration and a reference (UTR) column are used when present.
// Amounts are read as text into integer paise, never as floats. Rows that move no money (opening balance, headings) are skipped.
const { AppError } = require('../errors');

const MAX_LINES = 5000;
const MONTHS = { jan: 1, feb: 2, mar: 3, apr: 4, may: 5, jun: 6, jul: 7, aug: 8, sep: 9, oct: 10, nov: 11, dec: 12 };
const NAMES = {
  date: ['date', 'txndate', 'transactiondate', 'valuedate', 'postdate', 'tranxdate'],
  description: ['description', 'narration', 'particulars', 'remarks', 'transactiondescription', 'transactionremarks'],
  utr: ['utr', 'utrno', 'reference', 'referenceno', 'refno', 'chqrefno', 'chequerefno', 'txnid', 'transactionid'],
  credit: ['credit', 'creditamount', 'deposit', 'deposits', 'depositamt', 'cr'],
  debit: ['debit', 'debitamount', 'withdrawal', 'withdrawals', 'withdrawalamt', 'dr'],
};
const norm = (h) => String(h).toLowerCase().replace(/[^a-z]/g, '');

// RFC 4180: quoted cells may hold commas, quotes ("") and line breaks.
function parseCsv(text) {
  const rows = [];
  let row = []; let cell = ''; let quoted = false;
  const src = text.replace(/^﻿/, '');
  for (let i = 0; i < src.length; i += 1) {
    const ch = src[i];
    if (quoted) {
      if (ch === '"') { if (src[i + 1] === '"') { cell += '"'; i += 1; } else quoted = false; } else cell += ch;
    } else if (ch === '"' && cell === '') quoted = true;
    else if (ch === ',') { row.push(cell); cell = ''; } else if (ch === '\n' || ch === '\r') {
      if (ch === '\r' && src[i + 1] === '\n') i += 1;
      row.push(cell); cell = '';
      if (row.some((c) => c.trim() !== '')) rows.push(row);
      row = [];
    } else cell += ch;
  }
  row.push(cell);
  if (row.some((c) => c.trim() !== '')) rows.push(row);
  return rows;
}

const pad = (n) => String(n).padStart(2, '0');
// YYYY-MM-DD, DD/MM/YYYY, DD-MM-YYYY, DD/MM/YY, DD-Mon-YYYY → YYYY-MM-DD, or null.
function toIsoDate(raw) {
  const s = String(raw).trim();
  let y; let m; let d;
  let x;
  if ((x = /^(\d{4})-(\d{2})-(\d{2})/.exec(s))) [y, m, d] = [+x[1], +x[2], +x[3]];
  else if ((x = /^(\d{1,2})[/-](\d{1,2})[/-](\d{4}|\d{2})$/.exec(s))) [d, m, y] = [+x[1], +x[2], x[3].length === 2 ? 2000 + +x[3] : +x[3]];
  else if ((x = /^(\d{1,2})[ /-]([A-Za-z]{3})[a-z]*[ ,/-]*(\d{4}|\d{2})$/.exec(s))) [d, m, y] = [+x[1], MONTHS[x[2].toLowerCase()], x[3].length === 2 ? 2000 + +x[3] : +x[3]];
  else return null;
  const t = new Date(Date.UTC(y, (m || 0) - 1, d));
  return m && t.getUTCFullYear() === y && t.getUTCMonth() === m - 1 && t.getUTCDate() === d ? `${y}-${pad(m)}-${pad(d)}` : null;
}

// "1,23,456.50" / "₹ 500" / "" → paise; null when it is not an amount.
function toPaise(raw) {
  const s = String(raw ?? '').replace(/[₹,\s]|rs\.?|inr/gi, '');
  if (s === '' || s === '-') return 0;
  const m = /^(\d+)(?:\.(\d{1,2}))?$/.exec(s);
  return m ? Number(m[1]) * 100 + Number((m[2] ?? '').padEnd(2, '0') || 0) : null;
}

// Candidate reference tokens in a line: the reference column and any 8–30 character alphanumeric word in the narration.
function tokensOf(utr, description) {
  const found = new Set();
  const add = (t) => { const u = String(t).toUpperCase(); if (/^[A-Z0-9]{8,30}$/.test(u) && /\d/.test(u)) found.add(u); };
  if (utr) add(String(utr).replace(/[^A-Za-z0-9]/g, ''));
  for (const w of String(description ?? '').split(/[^A-Za-z0-9]+/)) add(w);
  return [...found];
}

function parseStatement(text) {
  const rows = parseCsv(String(text ?? ''));
  let hdr = -1; let col = {};
  for (let i = 0; i < Math.min(rows.length, 20) && hdr < 0; i += 1) {
    const heads = rows[i].map(norm);
    const at = Object.fromEntries(Object.entries(NAMES).map(([k, names]) => [k, heads.findIndex((h) => names.includes(h))]));
    if (at.date >= 0 && (at.credit >= 0 || at.debit >= 0)) { hdr = i; col = at; }
  }
  if (hdr < 0) throw new AppError(422, 'UNRECOGNISED_STATEMENT', 'Could not find a date and credit/debit columns');
  const lines = []; let skipped = 0;
  for (const r of rows.slice(hdr + 1)) {
    const date = toIsoDate(r[col.date] ?? '');
    const credit = col.credit >= 0 ? toPaise(r[col.credit]) : 0;
    const debit = col.debit >= 0 ? toPaise(r[col.debit]) : 0;
    if (!date || credit === null || debit === null || (credit > 0) === (debit > 0)) { skipped += 1; continue; } // headings, balances, malformed or two-sided rows
    if (lines.length >= MAX_LINES) throw new AppError(413, 'TOO_MANY_LINES', undefined, { max: MAX_LINES });
    const description = String(r[col.description] ?? '').trim().slice(0, 200);
    const utr = col.utr >= 0 ? String(r[col.utr] ?? '').trim().toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, 40) : '';
    lines.push({ n: lines.length + 1, date, description, utr, creditPaise: credit, debitPaise: debit, tokens: tokensOf(utr, description) });
  }
  if (!lines.length) throw new AppError(422, 'EMPTY_STATEMENT');
  return { lines, skipped };
}

module.exports = { parseCsv, parseStatement, toIsoDate, toPaise, tokensOf, MAX_LINES };
