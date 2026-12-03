# Module report — P3: admin home dashboard

**Status:** done (notifications screen restyle moved to P9) · **Date:** 2026-12-03

## Delivered (archive "Financial Flow & Collections")
`admin/lib/features/console/presentation/screens/overview_screen.dart`
- Header with "updated" time and **Sync** (re-reads overview, KPIs, notifications).
- 4 KPI cards: Outstanding portfolio (active loans), Collected today (payments), New applications (today),
  Overdue / at risk (loans · PAR). Each opens the matching queue.
- **Collection Efficiency**: collected ÷ lent out with a progress bar; lent out, collected, cash with agents, handovers to confirm.
- **Work Queues**: awaiting review, bank to verify, ready for payout, overdue — counts from `/overview`, each opens its queue.
- **Live Repayment Stream**: latest 8 completed payments (receipt, channel, time, amount) → opens the loan.
- **Financial Operations** chips: Applications, Loan Products, Home Banners, Audit Ledger.
- Money figures only for roles with `reports.read`; others still see the work queues.

## Server change
`/api/admin/analytics/kpis` now also returns `recentPayments` (newest first, completed only, **no customer personal data**:
paymentId, loanId, amountPaise, channel, receiptNo, at).

## Tests
- `server/test/integration/insights.test.js` (emulator): KPI figures + stream length ≤ 8, exact field set (no PII), newest-first order — 6/6 ✔
- `admin/test/dashboard_test.dart`: KPI parsing skips junk, recovery %, zero-division guard; admin sees figures/queues/stream;
  role without `reports.read` sees queues only — 3 ✔

Result: admin `flutter test` **97 passed**, analyze clean.
