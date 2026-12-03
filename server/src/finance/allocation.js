// Apply a payment to the oldest unpaid instalments first; a partial payment leaves the rest of that instalment due.
// Throws if the payment exceeds what is still owed (overpayments are rejected, never absorbed).
function allocate(installments, paymentPaise) {
  if (!Number.isSafeInteger(paymentPaise) || paymentPaise < 1) throw new RangeError('paymentPaise must be a positive integer');
  const open = installments.filter((i) => i.paidPaise < i.duePaise).sort((a, b) => a.n - b.n);
  const outstanding = open.reduce((s, i) => s + i.duePaise - i.paidPaise, 0);
  if (paymentPaise > outstanding) throw new RangeError('payment exceeds outstanding');
  let left = paymentPaise;
  const allocations = [];
  for (const i of open) {
    if (!left) break;
    const take = Math.min(left, i.duePaise - i.paidPaise);
    allocations.push({ n: i.n, amountPaise: take });
    left -= take;
  }
  return allocations;
}

// Partial payment with the rest carried forward: once `coverPaise` more is paid towards the oldest open instalment, its
// unpaid rest moves onto the next instalment (that instalment's amount grows; the total owed is unchanged).
// Returns the plan { fromN, toN, amountPaise }; throws a RangeError with `code` when there is nothing to carry.
function carryForward(installments, coverPaise) {
  const fail = (code) => Object.assign(new RangeError(code), { code });
  if (!Number.isSafeInteger(coverPaise) || coverPaise < 1) throw fail('NOTHING_TO_CARRY'); // only alongside a payment
  const sorted = [...installments].sort((a, b) => a.n - b.n);
  const at = sorted.findIndex((i) => i.paidPaise < i.duePaise);
  if (at < 0) throw fail('NOTHING_TO_CARRY');
  const from = sorted[at];
  const rest = from.duePaise - from.paidPaise - coverPaise;
  if (rest <= 0) throw fail('NOTHING_TO_CARRY'); // the payment already covers this instalment
  if (at + 1 >= sorted.length) throw fail('NO_NEXT_INSTALMENT'); // the last instalment cannot be pushed past the term
  return { fromN: from.n, toN: sorted[at + 1].n, amountPaise: rest };
}

module.exports = { allocate, carryForward };
