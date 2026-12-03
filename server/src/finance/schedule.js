// Due dates as 'YYYY-MM-DD' (UTC calendar dates). First instalment is one period after `startIso`.
// monthly: same day-of-month, clamped to month end (Jan 31 → Feb 28/29 → Mar 31). biweekly: every 15 days.
const pad = (n) => String(n).padStart(2, '0');
const iso = (d) => `${d.getUTCFullYear()}-${pad(d.getUTCMonth() + 1)}-${pad(d.getUTCDate())}`;

function parse(startIso) {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(startIso);
  const d = m && new Date(Date.UTC(+m[1], +m[2] - 1, +m[3]));
  if (!d || iso(d) !== startIso) throw new RangeError('invalid start date');
  return [+m[1], +m[2] - 1, +m[3]];
}

function dueDates(startIso, frequency, count) {
  const [y, mo, d] = parse(startIso);
  if (frequency !== 'monthly' && frequency !== 'biweekly') throw new RangeError(`unknown frequency ${frequency}`);
  return Array.from({ length: count }, (_, i) => {
    const k = i + 1;
    if (frequency === 'biweekly') return iso(new Date(Date.UTC(y, mo, d + 15 * k)));
    const t = mo + k;
    const yy = y + Math.floor(t / 12);
    const mm = t % 12;
    const dim = new Date(Date.UTC(yy, mm + 1, 0)).getUTCDate();
    return `${yy}-${pad(mm + 1)}-${pad(Math.min(d, dim))}`;
  });
}

// Due dates on the office's fixed EMI day(s) of the month (days 1..28, so every month has them):
//   monthly  → `days` = [D]       one instalment a month on D
//   biweekly → `days` = [D1, D2]  two a month, on D1 and D2 (D1 < D2)
// `start` is the customer's choice, made before signing:
//   'this_month' → the first EMI day still AHEAD of the payout date in the payout month (strictly after: paid out on
//                  the 12th with EMI day 15 → first EMI the 15th; paid out on the 15th or later → next month)
//   'next_month' → the first EMI day of the month after the payout
function dueDatesOnDays(startIso, frequency, count, days, start) {
  const [y, mo, d] = parse(startIso);
  const slots = [...days].sort((a, b) => a - b);
  const want = frequency === 'monthly' ? 1 : frequency === 'biweekly' ? 2 : 0;
  if (!want) throw new RangeError(`unknown frequency ${frequency}`);
  if (slots.length !== want || new Set(slots).size !== want || slots.some((x) => !Number.isInteger(x) || x < 1 || x > 28)) throw new RangeError('invalid EMI days');
  if (start !== 'this_month' && start !== 'next_month') throw new RangeError('invalid EMI start');
  // Position in the sequence (month offset, slot index) of the first EMI.
  let month = 1;
  let slot = 0;
  if (start === 'this_month') {
    const ahead = slots.findIndex((x) => x > d);
    if (ahead !== -1) [month, slot] = [0, ahead];
  }
  return Array.from({ length: count }, () => {
    const t = mo + month;
    const out = `${y + Math.floor(t / 12)}-${pad((t % 12) + 1)}-${pad(slots[slot])}`;
    slot += 1;
    if (slot === slots.length) [slot, month] = [0, month + 1];
    return out;
  });
}

// `plan` (optional) = { days, start } frozen in the signed agreement; without it (loans signed before EMI days existed)
// the first instalment is one period after the start date, as before.
function buildSchedule(startIso, frequency, instalments, plan = null) {
  const dates = plan ? dueDatesOnDays(startIso, frequency, instalments.length, plan.days, plan.start) : dueDates(startIso, frequency, instalments.length);
  return instalments.map((duePaise, i) => ({ n: i + 1, dueDate: dates[i], duePaise, paidPaise: 0 }));
}

module.exports = { dueDates, dueDatesOnDays, buildSchedule };
