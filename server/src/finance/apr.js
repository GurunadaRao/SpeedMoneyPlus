// Nominal APR (period IRR × periods per year, in %) from real cash flows: +net paid out now, −each instalment.
// Display/disclosure only — never used to move money, so floats are fine here.
function nominalApr(netPaise, instalments, periodsPerYear) {
  const npv = (r) => instalments.reduce((s, x, i) => s + x / (1 + r) ** (i + 1), -netPaise);
  if (npv(0) <= 0) return 0;
  let lo = 0, hi = 100; // per-period rate; npv is decreasing in r
  for (let i = 0; i < 200; i++) {
    const mid = (lo + hi) / 2;
    if (npv(mid) > 0) lo = mid; else hi = mid;
  }
  return Math.round(((lo + hi) / 2) * periodsPerYear * 10000) / 100;
}

module.exports = { nominalApr };
