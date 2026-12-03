// Accounting (J1–J8, D8/F16): management accounts DERIVED from the loan ledger. Nothing here sits on a payment path:
// a daily snapshot walks the disbursed loans, classifies each one and posts the totals to a small chart of accounts.
//   loan_classification/{loanId} = { loanId, status, dpd, bucket, npa, outstandingPaise, principalOutstandingPaise, provisionPaise, asOf }
//   gl_snapshots/{YYYY-MM-DD}    = { date, accounts{code:signedPaise (debit positive)}, portfolio{…}, loans, createdAt }
// Method (flat-rate loans): each instalment splits into principal, interest and late-fee parts in proportion to its amount; a
// payment splits the same way. Interest accrues straight-line from disbursal to the last due date. Fees are GST-inclusive.
// Write-offs clear every remaining part (an expense). The balancing figure (3000) is the funding the books imply.
// ponytail: one instalment read per loan per snapshot; a materialised per-loan ledger if the book passes ~50k loans.
const { z } = require('zod');
const { db } = require('../config/firebase');
const { AppError } = require('../errors');
const { toCsv } = require('../lib/csv');
const { istDate } = require('../loans/common');

const POLICY = {
  gstBps: 1800,
  // provision on principal outstanding, in basis points (confirm with the auditor before relying on these)
  provisionBps: { standard: 40, sma0: 200, sma1: 200, sma2: 200, substandard: 1000, doubtful: 4000, loss: 10000 },
  npaDpd: 91,
};

const CHART = [
  { code: '1100', name: 'Cash and bank', type: 'asset' },
  { code: '1200', name: 'Loan receivable (principal)', type: 'asset' },
  { code: '1210', name: 'Interest receivable (negative = unearned)', type: 'asset' },
  { code: '1220', name: 'Late fee receivable', type: 'asset' },
  { code: '1300', name: 'Cash held by agents', type: 'asset' },
  { code: '2100', name: 'Provision for loan losses', type: 'contra_asset' },
  { code: '2300', name: 'GST payable on fees', type: 'liability' },
  { code: '3000', name: 'Capital and borrowings (balancing figure)', type: 'equity' },
  { code: '4100', name: 'Interest income', type: 'income' },
  { code: '4200', name: 'Fee income (net of GST)', type: 'income' },
  { code: '4300', name: 'Late fee income', type: 'income' },
  { code: '5100', name: 'Provision expense', type: 'expense' },
  { code: '5200', name: 'Write-off expense', type: 'expense' },
  { code: '5300', name: 'Waiver loss (principal forgiven)', type: 'expense' },
];
const sum = (xs) => xs.reduce((s, x) => s + x, 0);
const dayNo = (iso) => Math.floor(Date.parse(`${iso}T00:00:00Z`) / 86400e3);

function bucketOf(dpd, loan) {
  if (loan.status === 'CLOSED') return loan.closedAs === 'written_off' ? 'written_off' : 'closed';
  if (dpd <= 0) return 'standard';
  if (dpd <= 30) return 'sma0';
  if (dpd <= 60) return 'sma1';
  if (dpd <= 90) return 'sma2';
  if (dpd <= 455) return 'substandard';
  return dpd <= 1185 ? 'doubtful' : 'loss';
}

// Pure: everything the books need to know about one disbursed loan on `today` (YYYY-MM-DD).
function positionOf(loan, insts, today) {
  const P = loan.terms.principalPaise + (loan.topUpPrincipalPaise || 0); // a top-up adds principal to the same schedule
  const F = loan.quote?.chargesPaise ?? 0;
  const late = (i) => i.lateFeePaise || 0;
  const D = sum(insts.map((i) => i.duePaise));
  const L = sum(insts.map(late));
  const Dbase = D - L;
  const Ie = Math.max(0, Dbase - P); // interest still contractual after waivers and rebates
  const waiverLoss = Math.max(0, P - Dbase);
  const writtenOff = loan.closedAs === 'written_off';

  let pp = 0; let pi = 0; let pl = 0; let woP = 0; let woI = 0; let woL = 0; let prinTotal = 0;
  for (const i of insts) {
    const base = i.duePaise - late(i);
    const int = Dbase > 0 ? Math.round((base * Ie) / Dbase) : 0;
    const prin = base - int;
    prinTotal += prin;
    const paid = i.paidPaise;
    const l = i.duePaise ? Math.round((paid * late(i)) / i.duePaise) : 0;
    const n = i.duePaise ? Math.round((paid * int) / i.duePaise) : 0;
    const p = Math.max(0, paid - l - n);
    pl += l; pi += n; pp += p;
    if (writtenOff && i.status === 'written_off') { woL += late(i) - l; woI += int - n; woP += prin - p; }
  }
  const principalOutstanding = Math.max(0, prinTotal - pp - woP);
  const lastDue = insts.length ? insts[insts.length - 1].dueDate : today;
  const at = loan.disbursement?.disbursedAt;
  const disbursedOn = at ? istDate(at.toDate ? at.toDate() : at) : today;
  const span = Math.max(1, dayNo(lastDue) - dayNo(disbursedOn));
  const elapsed = Math.min(span, Math.max(0, dayNo(today) - dayNo(disbursedOn)));
  const accrued = writtenOff ? pi + woI : loan.status === 'CLOSED' ? Ie : Math.round((Ie * elapsed) / span);

  const overdue = insts.filter((i) => i.status !== 'written_off' && i.duePaise > i.paidPaise && i.dueDate < today).sort((a, b) => a.n - b.n)[0];
  const dpd = loan.status === 'ACTIVE' && overdue ? dayNo(today) - dayNo(overdue.dueDate) : 0;
  const bucket = bucketOf(dpd, loan);
  const outstanding = loan.status === 'ACTIVE' ? sum(insts.map((i) => (i.status === 'written_off' ? 0 : i.duePaise - i.paidPaise))) : 0;
  const provisionPaise = loan.status === 'ACTIVE' ? Math.round((principalOutstanding * (POLICY.provisionBps[bucket] ?? 0)) / 10000) : 0;
  const dueNow = insts.filter((i) => i.dueDate <= today);

  return {
    dpd, bucket, npa: dpd >= POLICY.npaDpd, outstandingPaise: outstanding, principalOutstandingPaise: principalOutstanding, provisionPaise,
    disbursedPaise: P, netDisbursedPaise: loan.quote?.netDisbursalPaise ?? P - F, feesPaise: F, collectedPaise: sum(insts.map((i) => i.paidPaise)),
    interestAccruedPaise: accrued, interestCollectedPaise: pi, lateFeesChargedPaise: L, lateFeesCollectedPaise: pl,
    writtenOffPaise: woP + woI + woL, waiverLossPaise: waiverLoss,
    dueToDatePaise: sum(dueNow.map((i) => i.duePaise)), collectedOnDuePaise: sum(dueNow.map((i) => Math.min(i.paidPaise, i.duePaise))),
    principalReceivablePaise: principalOutstanding, interestReceivablePaise: accrued - pi - woI, lateFeeReceivablePaise: L - pl - woL,
  };
}

// Pure: post a list of positions (plus cash held by agents) to the chart of accounts. Debit-positive; the plug balances it.
function postAccounts(positions, agentCashPaise) {
  const s = (k) => sum(positions.map((p) => p[k]));
  const gst = Math.round((s('feesPaise') * POLICY.gstBps) / (10000 + POLICY.gstBps));
  const provision = s('provisionPaise');
  const a = {
    '1100': s('collectedPaise') - agentCashPaise - s('netDisbursedPaise'),
    '1200': s('principalReceivablePaise'), '1210': s('interestReceivablePaise'), '1220': s('lateFeeReceivablePaise'), '1300': agentCashPaise,
    '2100': -provision, '2300': -gst,
    '4100': -s('interestAccruedPaise'), '4200': -(s('feesPaise') - gst), '4300': -s('lateFeesChargedPaise'),
    '5100': provision, '5200': s('writtenOffPaise'), '5300': s('waiverLossPaise'),
  };
  a['3000'] = -sum(Object.values(a)); // the balancing figure keeps debits equal to credits
  return a;
}

const bucketsEmpty = () => Object.fromEntries(['standard', 'sma0', 'sma1', 'sma2', 'substandard', 'doubtful', 'loss'].map((b) => [b, { loans: 0, principalPaise: 0 }]));

async function readLoanPositions(today) {
  const positions = [];
  const writes = [];
  for (const status of ['ACTIVE', 'CLOSED']) {
    let last = null;
    for (;;) {
      let q = db().collection('loans').where('status', '==', status).orderBy('loanId').limit(200);
      if (last) q = q.startAfter(last);
      const snap = await q.get();
      if (snap.empty) break;
      last = snap.docs[snap.docs.length - 1].get('loanId');
      for (const d of snap.docs) {
        const loan = d.data();
        if (!loan.disbursement?.disbursedAt) continue;
        const insts = (await db().collection(`loan_schedules/${loan.loanId}/installments`).get()).docs.map((x) => x.data()).sort((x, y) => x.n - y.n);
        const pos = positionOf(loan, insts, today);
        positions.push(pos);
        writes.push([loan.loanId, {
          loanId: loan.loanId, status: loan.status, dpd: pos.dpd, bucket: pos.bucket, npa: pos.npa, outstandingPaise: pos.outstandingPaise,
          principalOutstandingPaise: pos.principalOutstandingPaise, provisionPaise: pos.provisionPaise, disbursedPaise: pos.disbursedPaise, asOf: today,
        }]);
      }
      if (snap.size < 200) break;
    }
  }
  return { positions, writes };
}

async function agentCash() {
  return sum((await db().collection('agents').get()).docs.map((d) => d.data().cashInHandPaise || 0));
}

const dateParam = (v, name = 'date') => {
  const r = z.string().regex(/^\d{4}-\d{2}-\d{2}$/, `${name} must be YYYY-MM-DD`).safeParse(v ?? istDate());
  if (!r.success) throw new AppError(400, 'VALIDATION_ERROR', r.error.issues[0].message);
  return r.data;
};

// Walks the book and writes the day's snapshot and per-loan classification. Safe to re-run (it overwrites the same day).
async function snapshot(rawDate, { by = 'system' } = {}) {
  const date = dateParam(rawDate);
  const { positions, writes } = await readLoanPositions(date);
  const accounts = postAccounts(positions, await agentCash());
  const buckets = bucketsEmpty();
  for (const p of positions.filter((x) => buckets[x.bucket])) { buckets[p.bucket].loans += 1; buckets[p.bucket].principalPaise += p.principalOutstandingPaise; }
  const aum = sum(Object.values(buckets).map((b) => b.principalPaise));
  const over = (days) => sum(positions.filter((p) => p.dpd > days).map((p) => p.principalOutstandingPaise));
  const portfolio = {
    aumPaise: aum, activeLoans: positions.filter((p) => p.outstandingPaise > 0).length, buckets,
    disbursedPaise: sum(positions.map((p) => p.disbursedPaise)), collectedPaise: sum(positions.map((p) => p.collectedPaise)),
    dueToDatePaise: sum(positions.map((p) => p.dueToDatePaise)), collectedOnDuePaise: sum(positions.map((p) => p.collectedOnDuePaise)),
    par30Paise: over(30), par60Paise: over(60), par90Paise: over(90), npaPaise: sum(positions.filter((p) => p.npa).map((p) => p.principalOutstandingPaise)),
    provisionPaise: sum(positions.map((p) => p.provisionPaise)), writtenOffPaise: sum(positions.map((p) => p.writtenOffPaise)),
  };
  for (let i = 0; i < writes.length; i += 400) {
    const batch = db().batch();
    for (const [id, doc] of writes.slice(i, i + 400)) batch.set(db().doc(`loan_classification/${id}`), doc);
    await batch.commit();
  }
  await db().doc(`gl_snapshots/${date}`).set({ date, accounts, portfolio, loans: positions.length, createdAt: new Date(), by });
  return { date, loans: positions.length };
}

async function runSnapshot(adminId, raw = {}) {
  const out = await snapshot(raw.date, { by: adminId });
  await db().collection('audit_events').add({ type: 'accounting_snapshot', uid: adminId, at: new Date(), meta: { date: out.date, loans: out.loans } });
  return out;
}

// ── reports ──
async function snap(date) {
  const s = await db().doc(`gl_snapshots/${date}`).get();
  if (!s.exists) throw new AppError(404, 'NO_SNAPSHOT', `no accounting snapshot for ${date}; run one first`);
  return s.data();
}
const named = (code, amountPaise) => ({ code, name: CHART.find((a) => a.code === code).name, amountPaise });

async function trialBalance(rawDate) {
  const date = dateParam(rawDate);
  const s = await snap(date);
  const lines = CHART.map((a) => {
    const v = s.accounts[a.code] ?? 0;
    return { code: a.code, name: a.name, type: a.type, debitPaise: v > 0 ? v : 0, creditPaise: v < 0 ? -v : 0 };
  });
  return { date, lines, totalDebitPaise: sum(lines.map((l) => l.debitPaise)), totalCreditPaise: sum(lines.map((l) => l.creditPaise)) };
}

async function pnl(rawFrom, rawTo) {
  const to = dateParam(rawTo, 'to');
  const from = dateParam(rawFrom ?? `${to.slice(0, 7)}-01`, 'from');
  if (from > to) throw new AppError(400, 'VALIDATION_ERROR', 'from is after to');
  const end = await snap(to);
  const before = await db().doc(`gl_snapshots/${istDate(new Date(Date.parse(`${from}T00:00:00Z`) - 86400e3))}`).get();
  const start = before.exists ? before.data().accounts : {};
  const delta = (code) => (end.accounts[code] ?? 0) - (start[code] ?? 0);
  const income = ['4100', '4200', '4300'].map((c) => named(c, -delta(c)));
  const expenses = ['5100', '5200', '5300'].map((c) => named(c, delta(c)));
  const totalIncomePaise = sum(income.map((l) => l.amountPaise));
  const totalExpensesPaise = sum(expenses.map((l) => l.amountPaise));
  return { from, to, openingSnapshot: before.exists, income, expenses, totalIncomePaise, totalExpensesPaise, netProfitPaise: totalIncomePaise - totalExpensesPaise };
}

async function balanceSheet(rawDate) {
  const date = dateParam(rawDate);
  const a = (await snap(date)).accounts;
  const v = (c) => a[c] ?? 0;
  const unearned = Math.max(0, -v('1210'));
  const assets = [named('1100', v('1100')), named('1200', v('1200')), named('1210', Math.max(0, v('1210'))), named('1220', v('1220')), named('1300', v('1300')), named('2100', v('2100'))];
  const liabilities = [named('2300', -v('2300'))].concat(unearned ? [{ code: '1210', name: 'Unearned interest', amountPaise: unearned }] : []);
  const earnings = -(v('4100') + v('4200') + v('4300')) - (v('5100') + v('5200') + v('5300'));
  const equity = [named('3000', -v('3000')), { code: 'RE', name: 'Current earnings', amountPaise: earnings }];
  return {
    date, assets, liabilities, equity, totalAssetsPaise: sum(assets.map((l) => l.amountPaise)),
    totalLiabilitiesAndEquityPaise: sum(liabilities.map((l) => l.amountPaise)) + sum(equity.map((l) => l.amountPaise)),
  };
}

async function investorReport(rawDate) {
  const date = dateParam(rawDate);
  const { portfolio: p } = await snap(date);
  const bps = (n, d) => (d > 0 ? Math.round((n * 10000) / d) : 0);
  return {
    date, aumPaise: p.aumPaise, activeLoans: p.activeLoans, disbursedPaise: p.disbursedPaise, collectedPaise: p.collectedPaise,
    collectionEfficiencyBps: bps(p.collectedOnDuePaise, p.dueToDatePaise),
    parBps: { par30: bps(p.par30Paise, p.aumPaise), par60: bps(p.par60Paise, p.aumPaise), par90: bps(p.par90Paise, p.aumPaise) },
    grossNpaBps: bps(p.npaPaise, p.aumPaise), provisionPaise: p.provisionPaise, provisionCoverageBps: bps(p.provisionPaise, p.aumPaise),
    writtenOffPaise: p.writtenOffPaise, buckets: p.buckets,
  };
}

// Regulatory extracts (CSV). Loan ids only: no names, phones or identifiers.
const col = (key) => ({ header: key, key });
async function npaRegisterCsv() {
  const snapDocs = await db().collection('loan_classification').where('npa', '==', true).orderBy('dpd', 'desc').limit(5000).get();
  return toCsv(snapDocs.docs.map((d) => d.data()), ['loanId', 'dpd', 'bucket', 'principalOutstandingPaise', 'outstandingPaise', 'provisionPaise', 'asOf'].map(col));
}
async function loanBookCsv() {
  const snapDocs = await db().collection('loan_classification').where('status', '==', 'ACTIVE').orderBy('loanId').limit(5000).get();
  return toCsv(snapDocs.docs.map((d) => d.data()), ['loanId', 'disbursedPaise', 'outstandingPaise', 'dpd', 'bucket', 'provisionPaise', 'asOf'].map(col));
}

const chart = () => ({ accounts: CHART, policy: { gstBps: POLICY.gstBps, provisionBps: POLICY.provisionBps, npaDpd: POLICY.npaDpd } });

module.exports = { positionOf, postAccounts, bucketOf, snapshot, runSnapshot, trialBalance, pnl, balanceSheet, investorReport, npaRegisterCsv, loanBookCsv, chart, POLICY, CHART };
