// Key Facts Statement + Sanction Letter, laid out as docs/templates-source/SANCTION.pdf (it replaces the e-sign
// agreement). One ordered list of blocks feeds both the signed PDF (compose.js) and the customer's e-sign screen (the
// key facts API), so what the customer reads before signing is what is printed after. Values come only from the frozen
// KFS: the loan's quote and terms, and the policy and grievance officer copied into it when it was built.
//
// Blocks: { t: 'title' | 'subtitle' | 'p' | 'table' | 'accept' | 'stamp' | 'break', ... }
//   p      { x, b?, i?, right? }
//   table  { cols, rows: [[cell]] }  cell = { x, span, b }; the spans of a row add up to `cols`
//   accept { x, evidence }           the acceptance line; `evidence` = OTP signing time once signed, else null
//   stamp  { left, right }           signatures row: company (left) and borrower (right); each a list of { x, b } lines
const { COMPANY } = require('./company');
const { splitEvenly } = require('../finance/pricing');
const { dueDates, dueDatesOnDays } = require('../finance/schedule');

const rs = (paise) => new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR', minimumFractionDigits: paise % 100 ? 2 : 0 }).format((paise || 0) / 100);
const istYmd = (d) => new Date(d.getTime() + 19800e3).toISOString().slice(0, 10);
const dmy = (ymd, sep = '/') => (ymd ? ymd.split('-').reverse().join(sep) : '—');
const days = (a, b) => Math.round((Date.parse(`${b}T00:00:00Z`) - Date.parse(`${a}T00:00:00Z`)) / 864e5);
const pct = (v) => `${Math.round(v * 100) / 100}%`;
const toDate = (v) => (v?.toDate ? v.toDate() : v instanceof Date ? v : v ? new Date(v) : null);

// ── amounts in words, Indian system (lakh, crore) ──
const ONES = ['', 'ONE', 'TWO', 'THREE', 'FOUR', 'FIVE', 'SIX', 'SEVEN', 'EIGHT', 'NINE', 'TEN', 'ELEVEN', 'TWELVE', 'THIRTEEN', 'FOURTEEN', 'FIFTEEN', 'SIXTEEN', 'SEVENTEEN', 'EIGHTEEN', 'NINETEEN'];
const TENS = ['', '', 'TWENTY', 'THIRTY', 'FORTY', 'FIFTY', 'SIXTY', 'SEVENTY', 'EIGHTY', 'NINETY'];
const two = (n) => (n < 20 ? ONES[n] : TENS[Math.floor(n / 10)] + (n % 10 ? `-${ONES[n % 10]}` : ''));
const three = (n) => [n >= 100 && `${ONES[Math.floor(n / 100)]} HUNDRED`, n % 100 && two(n % 100)].filter(Boolean).join(' AND ');
function words(n) {
  if (n === 0) return 'ZERO';
  const parts = [];
  for (const [div, name] of [[1e7, 'CRORE'], [1e5, 'LAKH'], [1e3, 'THOUSAND']]) {
    if (n >= div) { parts.push(`${words(Math.floor(n / div))} ${name}`); n %= div; }
  }
  if (n) parts.push(three(n));
  return parts.join(' ');
}
const inWords = (paise) => `INR ${words(Math.floor(paise / 100))}${paise % 100 ? ` AND ${words(paise % 100)} PAISE` : ''} ONLY`;

// Consecutive equal instalments as one line: [a, a, b] → "EMI 1–2" a, "EMI 3" b.
function runs(xs) {
  const out = [];
  xs.forEach((x, i) => {
    const last = out.at(-1);
    if (last && last.x === x) last.to = i + 1; else out.push({ x, from: i + 1, to: i + 1 });
  });
  return out.map((r) => ({ x: r.x, label: r.from === r.to ? `EMI ${r.from}` : `EMI ${r.from}–${r.to}` }));
}

// ── the policy snapshot, in the KFS's words ──
const penal = (p) => (p?.lateFee?.enabled ? `${rs(p.lateFee.feePaise)} per overdue instalment, charged once if unpaid ${p.lateFee.graceDays} days after the due date (never compounded)` : 'Nil');
const bounce = (p) => (p?.bounceFeePaise > 0 ? `${rs(p.bounceFeePaise)} per auto-debit (NACH) bounce` : 'NA');
function foreclosure(p) {
  const f = p?.foreclosure;
  if (!f?.enabled) return 'NA';
  const fee = f.feeBps > 0 ? `${f.feeBps / 100}% of the principal still outstanding` : 'Nil';
  const after = f.minPaidInstalments > 0 ? ` (allowed after ${f.minPaidInstalments} paid instalment${f.minPaidInstalments > 1 ? 's' : ''})` : '';
  return f.rebateBps > 0 ? `${fee}${after}; ${f.rebateBps / 100}% of the future interest is waived` : `${fee}${after}`;
}
const coolingOff = (p) => (p?.coolingOff?.enabled ? `${p.coolingOff.days} day${p.coolingOff.days === 1 ? '' : 's'}` : 'NA');

// ── block helpers ──
const c = (x, span = 1, b = false) => ({ x: String(x), span, b });
const B = (x, span = 1) => c(x, span, true);
const p = (x, o = {}) => ({ t: 'p', x, ...o });
const table = (cols, rows) => ({ t: 'table', cols, rows });

const ACCEPT = 'I have read and understood the Key Fact Statement and Sanction Letter issued by the Lender with respect to my loan application and accept the same.';
const RECOVERY = '7.2(d). The Company may engage and authorize individuals or agencies to exercise the rights related to the collection and recovery of the Loan on its behalf. The Borrower further consents to the sharing of their necessary information or data, including details of the Loan and any default, with such individuals or agencies, as required for the mentioned purpose.';
const GRIEVANCE = '8.7. The Borrower may raise grievances, if any, in accordance with the Grievance Redressal Mechanism of the Company provided on the Platform.';

/**
 * @param kfs       the frozen Key Facts (agreement.service buildKfs)
 * @param signedAt  OTP signing time (Date | Timestamp) or null before signing
 * @param asOf      "today" for the expected dates before signing (the signing date is used once signed)
 */
function sanctionBlocks(kfs, { signedAt = null, asOf = new Date() } = {}) {
  const q = kfs.quote;
  const t = kfs.terms;
  const n = q.instalments.length;
  const signed = toDate(signedAt);
  const lender = COMPANY.lenderName;
  const officer = { ...COMPANY.grievanceOfficer, ...(kfs.officer || {}) };
  const sanctionDate = dmy(kfs.sanctionedOn, '-');
  const term = `${t.tenureMonths} month${t.tenureMonths === 1 ? '' : 's'}`;
  const type = t.frequency === 'biweekly' ? 'Fortnightly (twice a month)' : 'Monthly';
  const rate = `${t.flatRateBps / 100}%`;
  const epi = runs(q.instalments);
  const epiLines = epi.map((r) => `${rs(r.x)} (${r.label})`).join('\n');
  const charges = q.charges?.length ? q.charges.map((x) => `${rs(x.amountPaise)} ${x.label} (Upfront)`).join('\n') : 'NA';
  const aprText = `${pct(q.aprPercent)} (Calculated on Annual basis)\n${pct((q.aprPercent * t.tenureMonths) / 12)} (Calculated on Loan tenor)`;

  // Expected dates: if the money is paid out on the signing day (or today, before signing). The disbursement invoice
  // and the loan's schedule carry the real dates.
  const base = istYmd(signed || asOf);
  const plan = kfs.repayment?.emiPlan;
  const due = plan ? dueDatesOnDays(base, t.frequency, n, plan.days, plan.start) : dueDates(base, t.frequency, n);
  const commence = `${days(base, due[0])} days`;
  const principal = splitEvenly(q.principalPaise, n);
  let outstanding = q.principalPaise;
  const schedule = q.instalments.map((inst, i) => {
    const row = [c(i + 1), c(rs(outstanding)), c(rs(principal[i])), c(rs(0)), c(rs(0)), c(rs(inst - principal[i])), c(rs(inst)), c(dmy(due[i]))];
    outstanding -= principal[i];
    return row;
  });
  const signedTime = signed ? `${signed.toLocaleString('en-IN', { timeZone: 'Asia/Kolkata', day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit', second: '2-digit', hour12: true }).toUpperCase()} IST` : null;
  const evidence = signedTime ? `Accepted electronically with OTP on ${signedTime}` : null;

  return [
    { t: 'title', x: 'Key Facts Statement' },
    { t: 'subtitle', x: 'Part 1 (Interest rate and fees/charges)' },
    p(`Loan Sanction date- ${sanctionDate}`, { b: true }),
    p(`Name of the borrower- ${kfs.borrower.name}`, { b: true }),
    table(8, [
      [c('1'), B('Loan proposal/ account No.', 2), c(kfs.loanId, 2), B('Type of Loan', 2), c(kfs.product.title)],
      [c('2'), B('Sanctioned Loan amount (in Rupees)', 3), c(rs(q.principalPaise), 4)],
      [c('3'), B('Disbursal schedule\n(i) Disbursement in stages or 100% upfront.\n(ii) If it is stage wise, mention the clause of loan agreement having relevant details', 3), c('100% Upfront', 4)],
      [c('4'), B('Loan term (year/months/days)', 3), c(term, 4)],
      [c('5'), B('Instalment details', 7)],
      [B('Type of instalments', 2), B('Number of EPIs'), B('EPI (₹)', 2), B('Commencement of repayment, post sanction', 3)],
      [c(type, 2), c(n), c(epiLines, 2), c(commence, 3)],
      [c('6'), B('Interest rate (%) and type (fixed or floating or hybrid)', 4), c(`${rate} Fixed (flat, on the sanctioned principal for the full term)`, 3)],
      [c('7'), B('Additional Information in case of Floating rate of interest', 7)],
      [B('Reference Benchmark'), B('Benchmark rate (%) (B)'), B('Spread (%) (S)'), B('Final rate (%) R = (B) + (S)'), B('Reset periodicity (Months)', 2), B('Impact of change in the reference benchmark (for 25 bps change in R, change in:)', 2)],
      [c(''), c(''), c(''), c(''), B('B'), B('S'), B('EPI (₹)'), B('No. of EPIs')],
      Array.from({ length: 8 }, () => c('NA')),
      [c('8'), B('Fee/ Charges', 7)],
      [c('', 2), B('Payable to the RE (A)', 3), B('Payable to a third party through RE (B)', 3)],
      [c('', 2), B('One-time/ Recurring'), B('Amount (in ₹) or Percentage (%) as applicable', 2), B('One-time/ Recurring'), B('Amount (in ₹) or Percentage (%) as applicable', 2)],
      [c('(i)'), B('Processing fees'), c(q.charges?.length ? 'One-time' : 'NA'), c(charges, 2), c('NA'), c('NA', 2)],
      [c('(ii)'), B('Insurance charges'), c('NA'), c('', 2), c('NA'), c('NA', 2)],
      [c('(iii)'), B('Valuation fees'), c('NA'), c('', 2), c('NA'), c('NA', 2)],
      [c('(iv)'), B('Any other (please specify)'), c('NA'), c('', 2), c('NA'), c('NA', 2)],
      [c('9'), B('Annual Percentage Rate (APR)', 3), c(aprText, 4)],
      [c('10'), B('Details of Contingent Charges (in ₹ or %, as applicable)', 7)],
      [c('(i)'), c('Penal charges, if any, in case of delayed payment', 5), c(penal(kfs.policy), 2)],
      [c('(ii)'), c('Other penal charges, if any', 5), c(bounce(kfs.policy), 2)],
      [c('(iii)'), c('Foreclosure charges, if applicable', 5), c(foreclosure(kfs.policy), 2)],
      [c('(iv)'), c('Charges for switching of loans from floating to fixed rate and vice versa', 5), c('NA', 2)],
      [c('(v)'), c('Any other charges', 5), c('NA', 2)],
    ]),
    { t: 'break' },
    { t: 'title', x: 'Part 2 (Other qualitative information)' },
    table(6, [
      [c('1'), B('Clause of Loan agreement relating to engagement of recovery agents', 2), B(RECOVERY, 3)],
      [c('2'), B('Clause of Loan agreement which details grievance redressal mechanism', 2), B(GRIEVANCE, 3)],
      [c('3'), B('Phone number and email id of the nodal grievance redressal officer', 2),
        B(`Name: ${officer.name}\nDesignation: ${officer.designation}\nAddress: ${officer.address}\n\nMail id: ${officer.email}\nPhone Number: ${officer.phone}\nTiming: ${officer.hours || '—'}`, 3)],
      [c('4'), B('Whether the loan is, or in future maybe, subject to transfer to other REs or securitisation (Yes/ No)', 2), c('Yes', 3)],
      [c('5'), B('In case of lending under collaborative lending arrangements (e.g., co-lending/ outsourcing), following additional details may be furnished:', 5)],
      [B('Name of the originating RE, along with its funding proportion', 2), B('Name of the partner RE along with its proportion of funding', 2), B('Blended rate of interest', 2)],
      [c('NA', 2), c('NA', 2), c('NA', 2)],
      [c('6'), B('In case of digital loans, following specific disclosures may be furnished:', 5)],
      [B('(i) Cooling off/look-up period\n*Upfront processing fee shall be retained in the event of exit during cooling-off period', 4), c(coolingOff(kfs.policy), 2)],
    ]),
    table(8, [
      [B('Detailed Repayment/Account Statement Schedule', 8)],
      ['Instalment No.', 'Outstanding Principal (in Rupees)', 'Principal (in Rupees)', 'Post Fee', 'GST', 'Interest (in Rupees)', 'Instalment (in Rupees)', 'Due Date'].map((x) => B(x)),
      ...schedule,
    ]),
    p(`Due dates are expected dates if the money is paid out on ${dmy(base)}; your disbursement invoice and loan schedule carry the final dates.`, { i: true }),
    p('COMPUTATION OF APR', { b: true }),
    table(6, [
      [B('Sr. No.'), B('Parameter', 3), B('Details', 2)],
      [c('1'), c('Sanctioned Loan amount (in Rupees)', 3), c(rs(q.principalPaise), 2)],
      [c('2'), c('Loan Term (in years/ months/ days)', 3), c(term, 2)],
      [c('a)'), c('No. of instalments for payment of principal, in case of non-equated periodic loans', 3), c('-', 2)],
      [c('b)'), c('Type of EPI Amount of each EPI (in Rupees) and nos. of EPIs', 3), c(`${type}\n${epiLines}\nNo. of EPIs: ${n}`, 2)],
      [c('c)'), c('No. of instalments for payment of capitalised interest, if any', 3), c('-', 2)],
      [c('d)'), c('Commencement of repayments, post sanction', 3), c(commence, 2)],
      [c('e)'), c('GST', 3), c(rs(0), 2)],
      [c('3'), c('Interest rate type (fixed or floating or hybrid)', 3), c('Fixed', 2)],
      [c('4'), c('Rate of Interest', 3), c(`${rate} (flat, for the full term)`, 2)],
      [c('5'), c('Total Interest Amount to be charged during the entire tenor of the loan as per the rate prevailing on sanction date (in Rupees)', 3), c(rs(q.interestPaise), 2)],
      [c('6'), c('Fee/ Charges payable (in Rupees) Note: Where such charges cannot be determined prior to sanction, NBFCs may indicate an upper ceiling', 3), c(`${rs(q.chargesPaise)} (Upfront)`, 2)],
      [c('A'), c(`Payable to ${lender}`, 3), c(`${rs(q.chargesPaise)} (Upfront)`, 2)],
      [c('B'), c(`Payable to third-party routed through ${lender}`, 3), c(rs(0), 2)],
      [c('7'), c('Net disbursed amount (1- 6 -2e) (in Rupees)', 3), c(rs(q.netDisbursalPaise), 2)],
      [c('8'), c('Total amount to be paid by the borrower', 3), c(rs(q.totalPayablePaise), 2)],
      [c('9'), c('Annual Percentage rate- Effective annualized interest rate (in percentage)', 3), c(aprText, 2)],
      [c('10'), c('Schedule of disbursement as per terms and conditions', 3), c(`${dmy(base)} (100% upfront, after e-sign)`, 2)],
      [c('11'), c('Due date of payment of instalment and interest', 3), c('Detailed schedule provided', 2)],
    ]),
    { t: 'accept', x: ACCEPT, evidence },
    { t: 'break' },
    { t: 'title', x: 'SANCTION LETTER' },
    p(`Date: ${sanctionDate}`, { b: true, right: true }),
    p('To,', { b: true }),
    p(`Mr./Ms. ${kfs.borrower.name}`, { b: true }),
    p('Subject: Loan Sanction Letter', { b: true }),
    p(`Ref: Loan Application No ${kfs.loanId}`, { b: true }),
    p('Dear Sir/Madam', { b: true }),
    p(`This has reference to your above referred application for a ${kfs.product.title} (Loan) on behalf of ${lender} and based on the details/ documents provided by you for verification through our Application.`, { b: true }),
    p('We are pleased to inform you about according of in principle sanction of a loan on the terms and conditions as mentioned below:', { b: true }),
    p(`I. Loan Amount: ${inWords(q.principalPaise)}`, { b: true }),
    p(`II. Rate of interest applicable to the loan: ${rate} flat for the full term, fixed on the sanction date.`, { b: true }),
    p('III. Type of Rate of Interest: Simple (flat, on the sanctioned principal)', { b: true }),
    p(`IV. Payment Mode: To be paid in name of ${COMPANY.markName} through the link on the Mobile Application.`, { b: true }),
    p(`V. Repayment tenure: ${term}`, { b: true }),
    p(`VI. Applicable EMI: ${epi.map((r) => (epi.length > 1 ? `${inWords(r.x)} (${r.label})` : inWords(r.x))).join('; ')}`, { b: true }),
    p('VII. Validity of this offer: This sanction/offer letter will automatically stand withdrawn if the disbursement is not availed of within 7 (seven) working days from the date of issue of this sanction letter.', { b: true }),
    p('VIII. Consequent to the Sanction letter and on sanction of Loan Amount the Loan Agreement be tendered.', { b: true }),
    p('IX. Also the Company reserves the right to cancel the Application on valid grounds before the disbursement of Loan Amount as mentioned.', { b: true }),
    p("In the event of default or non-payment of dues beyond the applicable period, the Borrower's loan account may be classified as a Non-Performing Asset (NPA) and, where applicable, may subsequently be written off in accordance with the Company's policies and applicable laws, regulations, and guidelines issued by the Reserve Bank of India (RBI).", { b: true, i: true }),
    p(`For and on the behalf of ${COMPANY.markName}`, { b: true }),
    // One row: the company's digital signature on the left, the borrower's signature (from KYC) on the right, same size
    // and baseline, each with its lines underneath.
    {
      t: 'stamp',
      left: [{ x: `Name: ${COMPANY.signatory.name}`, b: true }, { x: 'Authorized Representative' }, { x: `Designation: ${COMPANY.signatory.designation}`, b: true }],
      right: [{ x: `Name: ${kfs.borrower.name}`, b: true }, { x: 'Borrower' }, { x: signedTime ? `Signed on ${signedTime}` : 'Signs with OTP', b: true }],
    },
    { t: 'accept', x: ACCEPT, evidence },
  ];
}

module.exports = { sanctionBlocks, inWords, runs };
