// Account statement (E10): a chronological ledger of one loan for the customer: disbursal, instalments falling due, late fees,
// payments and reversals, with a running balance (what is owed after each line). Built from the instalments and payments,
// so it always agrees with them. Dates are IST calendar dates; future instalments are listed apart as "upcoming".
//   line = { date, type: disbursed|due|late_fee|payment|reversal, description, debitPaise, creditPaise, balancePaise }
const { db } = require('../config/firebase');
const { toCsv } = require('../lib/csv');
const { istDate } = require('./common');
const { ownedLoan } = require('./application.service');
const { installmentsOf } = require('./payments.service');

const iso = (v) => (v?.toDate ? v.toDate() : v instanceof Date ? v : null);

// Pure: instalments + payments -> statement (so it can be unit-tested without Firestore).
function build(loan, insts, pays, today = istDate()) {
  const lines = [];
  const at = iso(loan.disbursement?.disbursedAt);
  const principal = loan.terms.principalPaise;
  const fees = loan.quote?.chargesPaise ?? 0;
  if (at) lines.push({ date: istDate(at), order: 0, type: 'disbursed', description: 'Loan disbursed', debitPaise: 0, creditPaise: 0, note: { principalPaise: principal, feesPaise: fees, netPaise: principal - fees } });
  const upcoming = [];
  for (const i of insts) {
    const late = i.lateFeePaise || 0;
    const base = i.duePaise - late;
    const row = { date: i.dueDate, order: 1, type: 'due', description: `Instalment ${i.n} due`, debitPaise: base, creditPaise: 0 };
    if (i.dueDate > today) { upcoming.push({ n: i.n, dueDate: i.dueDate, duePaise: i.duePaise, paidPaise: i.paidPaise }); continue; }
    lines.push(row);
    if (late) lines.push({ date: i.lateFeeAt ? istDate(iso(i.lateFeeAt)) : i.dueDate, order: 2, type: 'late_fee', description: `Late fee, instalment ${i.n}`, debitPaise: late, creditPaise: 0 });
  }
  for (const p of pays) {
    const d = istDate(iso(p.createdAt));
    lines.push({ date: d, order: 3, type: 'payment', description: `Payment ${p.receiptNo || p.paymentId} (${p.channel})`, debitPaise: 0, creditPaise: p.amountPaise });
    if (p.status === 'reversed') lines.push({ date: istDate(iso(p.reversedAt) || iso(p.createdAt)), order: 4, type: 'reversal', description: `Payment ${p.receiptNo || p.paymentId} reversed`, debitPaise: p.amountPaise, creditPaise: 0 });
  }
  lines.sort((a, b) => a.date.localeCompare(b.date) || a.order - b.order);
  let balance = 0;
  const out = lines.map(({ order, ...l }) => { balance += l.debitPaise - l.creditPaise; return { ...l, balancePaise: balance }; });
  return {
    loanId: loan.loanId, asOf: today, lines: out, upcoming,
    totals: { dueToDatePaise: out.reduce((s, l) => s + l.debitPaise, 0) - out.filter((l) => l.type === 'reversal').reduce((s, l) => s + l.debitPaise, 0), paidPaise: out.reduce((s, l) => s + l.creditPaise, 0) - out.filter((l) => l.type === 'reversal').reduce((s, l) => s + l.debitPaise, 0), balancePaise: balance },
  };
}

async function statementOwn(uid, loanId) {
  const loan = await ownedLoan(uid, loanId);
  const [insts, pays] = await Promise.all([
    installmentsOf(loanId).orderBy('n', 'asc').get(),
    db().collection('loan_payments').where('loanId', '==', loanId).orderBy('createdAt', 'asc').limit(500).get(),
  ]);
  return build(loan, insts.docs.map((d) => d.data()), pays.docs.map((d) => d.data()));
}

async function statementCsvOwn(uid, loanId) {
  const s = await statementOwn(uid, loanId);
  const rupees = (p) => (p / 100).toFixed(2);
  return toCsv(s.lines, [
    { header: 'Date', key: 'date' }, { header: 'Description', key: 'description' },
    { header: 'Debit (INR)', value: (l) => (l.debitPaise ? rupees(l.debitPaise) : '') }, { header: 'Credit (INR)', value: (l) => (l.creditPaise ? rupees(l.creditPaise) : '') },
    { header: 'Balance (INR)', value: (l) => rupees(l.balancePaise) },
  ]);
}

// JSON by default; ?format=csv downloads it.
async function respondOwn(res, uid, loanId, format) {
  if (format !== 'csv') return res.json(await statementOwn(uid, loanId));
  res.set({ 'Content-Type': 'text/csv; charset=utf-8', 'Content-Disposition': 'attachment; filename="statement.csv"' });
  return res.send(await statementCsvOwn(uid, loanId));
}

module.exports = { build, statementOwn, statementCsvOwn, respondOwn };
