// Pure loan pricing. No I/O, no floats for money: everything is integer paise.
// Rule (business tables): interest = principal × TOTAL flat rate for the whole tenure (not per annum).
const { nominalApr } = require('./apr');

const FREQ = { monthly: { perMonth: 1, perYear: 12 }, biweekly: { perMonth: 2, perYear: 24 } };

const int = (v, name, min = 0) => {
  if (!Number.isSafeInteger(v) || v < min) throw new RangeError(`${name} must be an integer >= ${min}`);
  return v;
};

// round-half-up of a×b/10000 (b is basis points)
const bps = (a, b) => {
  const n = a * b;
  if (!Number.isSafeInteger(n)) throw new RangeError('amount too large');
  return Math.floor((n + 5000) / 10000);
};

// Charges come from admin config: { code, type: 'fixed' (value = paise) | 'percent' (value = bps of principal) }.
function chargeAmount(c, principalPaise) {
  if (c.type === 'fixed') return int(c.value, `charge ${c.code}`);
  if (c.type === 'percent') return bps(principalPaise, int(c.value, `charge ${c.code}`));
  throw new RangeError(`unknown charge type ${c.type}`);
}

// Spread `total` over n instalments; leftover paise go one each to the first instalments, so the sum is exact.
function splitEvenly(total, n) {
  const base = Math.floor(total / n);
  const rem = total - base * n;
  return Array.from({ length: n }, (_, i) => base + (i < rem ? 1 : 0));
}

function quote({ principalPaise, flatRateBps, tenureMonths, frequency = 'monthly', charges = [] }) {
  int(principalPaise, 'principalPaise', 1);
  int(flatRateBps, 'flatRateBps', 1);
  int(tenureMonths, 'tenureMonths', 1);
  const f = FREQ[frequency];
  if (!f) throw new RangeError(`unknown frequency ${frequency}`);

  const interestPaise = bps(principalPaise, flatRateBps);
  const totalPayablePaise = principalPaise + interestPaise;
  const instalments = splitEvenly(totalPayablePaise, tenureMonths * f.perMonth);

  const chargeLines = charges.map((c) => ({ code: c.code, amountPaise: chargeAmount(c, principalPaise) }));
  const chargesPaise = chargeLines.reduce((s, c) => s + c.amountPaise, 0);
  const netDisbursalPaise = principalPaise - chargesPaise;
  if (netDisbursalPaise <= 0) throw new RangeError('charges exceed principal');

  return {
    principalPaise, interestPaise, totalPayablePaise, instalments,
    charges: chargeLines, chargesPaise, netDisbursalPaise,
    aprPercent: nominalApr(netDisbursalPaise, instalments, f.perYear), // APR on what the customer actually receives
  };
}

module.exports = { quote, splitEvenly, chargeAmount, FREQ };
