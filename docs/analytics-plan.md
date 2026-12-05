# Admin Analytics — plan

**Status:** proposal, awaiting approval · **Date:** 2026-12-04 · **Scope:** a new **Analytics** screen in the admin app (`admin/`), fed by new read-only endpoints on the server (`server/`).

## 1. What we already have (reuse, don't rebuild)

| Exists | Where | What it gives |
|---|---|---|
| Dashboard KPIs | `GET /api/admin/analytics/kpis` (`insights.service.kpis`) | active loans, principal lent, outstanding, collected, overdue loans + amount, PAR, today's payments by channel, agent cash in hand |
| Daily collections | `GET /api/admin/analytics/collections?from&to` | per-day total, count and channel split (≤ 93 days) |
| Report builder | `/api/admin/reports*` | ad-hoc tables over loans, payments, agent collections, grievances, rewards, messages; CSV |
| Accounting | `/api/admin/accounting/*` | ledger, investor report, daily snapshot job |
| Agent performance | `/api/admin/agents/:id/performance` | per-agent month view |

**Gap:** these are scattered and mostly "right now" numbers. There's no single place to see **money out vs money in over a chosen period**, the **health of the book** (how late, how much), the **application funnel**, or **trends**.

## 2. The numbers (parameters to analyse)

All amounts in ₹ (stored as paise), dates in India time, every number filterable by **date range** and **product** (and **agent** where it applies).

### A. Money out — disbursements
- **Loans disbursed** (count) and **principal sanctioned** (₹).
- **Net amount paid to customers** (₹): principal minus upfront charges, the money that actually left the bank. *Today's dashboard labels principal as "disbursed"; we'll show both.*
- **Upfront charges earned** (platform + service charges) (₹).
- **Average ticket size**; split by **product**, **tenure** and **frequency** (monthly / every 15 days).
- **Time to disburse**: median days from application to payout.

### B. Money in — collections
- **Collected** (₹, count) in the period, by **channel**: online (Razorpay), agent cash, agent online, bank transfer, UPI, cash deposit.
- **Due in the period vs collected in the period**, giving **collection efficiency %** (the headline collections number).
- **On-time %**: instalments paid on or before their due date.
- **Partial payments / carry-forwards** (count, ₹ moved to later EMIs).
- **Upcoming dues**: next 7 and 30 days (₹, number of customers).
- **Interest vs principal collected**: derived proportionally (flat-rate EMIs: each instalment = principal/n + interest/n).

### C. Book health — portfolio and risk
- **Outstanding** (₹) and number of active loans.
- **Overdue buckets (DPD)**: 1–30, 31–60, 61–90, 90+ days past due, as ₹ and count each. **PAR 30 / PAR 90 %**.
- **Roll rate**: how much moved to a worse bucket since last month.
- **Late fees** charged vs collected; **waivers** and **write-offs** (₹, count); **foreclosures**.
- **Closed loans** in the period (normal vs foreclosed).

### D. Pipeline — application funnel
- Applications → KYC submitted → approved → bank verified → e-signed → disbursed, with **conversion % and drop-off at each step**.
- **Rejection rate** and top rejection reasons; **cancellations**.
- **Time in each stage** and **review SLA breaches**.

### E. Earnings
- **Interest earned (collected)**, **fees earned** (upfront + late fees), minus waivers and write-offs, giving **net income**.
- **Net cash flow** = collected − net paid out (per period, cumulative).
- **Portfolio yield** (annualised).

### F. Field — agents
- Per agent: **assigned loans, collected ₹, collection efficiency, overdue on their list**, cash in hand, handovers pending, visits, promises-to-pay kept %, **target vs achieved**.
- Leaderboard and the agents who need attention.

### G. Customers and cohorts
- **New vs repeat borrowers**, top-ups.
- **Vintage / cohort view**: loans grouped by disbursal month, showing % repaid and % overdue after 1, 2, 3… months. This is the best early warning that a product or month went bad.

## 3. The screen

New menu item **Analytics** (permission `reports.read`: admin, super admin, underwriter; not support, not agents).

```
┌ Analytics ────────────────────────────────────────────────────────────┐
│ [Today | 7 days | 30 days | This month | Last month | Custom]  Product ▾│
├ Overview │ Disbursements │ Collections │ Portfolio & risk │ Funnel │ Agents ┤
│ ┌Paid out┐ ┌Collected┐ ┌Collection eff.┐ ┌Outstanding┐ ┌PAR 30┐         │
│ │₹12.4L  │ │₹8.1L    │ │ 92%   ▲3%     │ │ ₹41.2L    │ │ 4.1% │         │
│ └────────┘ └─────────┘ └───────────────┘ └───────────┘ └──────┘         │
│  Money out vs money in (bar chart per day/week/month)                   │
│  Overdue buckets (stacked bar)        Channel split (donut)             │
│  Table + "Export CSV"                                                   │
└──────────────────────────────────────────────────────────────────────────┘
```

- Each tab = KPI tiles (with change vs previous period) + 1–2 charts + a drill-down table (tap a row to open the loan / agent) + **Export CSV**.
- Responsive: tiles wrap; charts stack on a phone.
- Chart library: **`fl_chart`** (the admin app has none today; one well-maintained dependency instead of hand-drawn charts).

## 4. How it is built

**Server**: one module `insights/analytics.service.js`, routes under `/api/admin/analytics/*`:

| Endpoint | Returns |
|---|---|
| `GET /analytics/overview?from&to&productId` | headline tiles + previous-period comparison |
| `GET /analytics/disbursements?from&to&productId&groupBy=day\|week\|month` | series + by-product table |
| `GET /analytics/collections?…` | extend the existing series: due vs collected, efficiency, channels, upcoming dues |
| `GET /analytics/portfolio?productId` | DPD buckets, PAR, roll rate, late fees, write-offs |
| `GET /analytics/funnel?from&to&productId` | stage counts, conversion, rejection reasons, TAT |
| `GET /analytics/agents?from&to` | per-agent table |
| `GET /analytics/cohorts?productId` | vintage matrix |

- Reads only, no personal data in responses (loan ids, amounts and counts only), every call audited like reports.
- **Speed**: Firestore aggregate queries (`count`/`sum`) for totals. A **nightly snapshot** `analytics_daily/{date}` (alongside the existing accounting snapshot job) stores each day's totals, so trends and cohorts read ~365 small documents instead of scanning every payment. Today's numbers are computed live.
- DPD per loan = days since its oldest unpaid instalment's due date. This is written onto the loan by the existing nightly overdue job (`summary.dpd`), so buckets become cheap `count`/`sum` queries.
- Indexes added to `firestore.indexes.json` for the new queries.

**Admin app**: `features/analytics/` (domain models → `AnalyticsRepository` → Riverpod providers → screen + one widget per tab), `fl_chart`, route `/analytics`.

## 5. Delivery in three steps

| Step | Contents | Why first |
|---|---|---|
| **1. Money** | Overview, Disbursements, Collections tabs; date range + product filter; CSV | answers "how much did we give, how much came back" |
| **2. Risk & pipeline** | Portfolio & risk (DPD buckets, PAR, roll rate, write-offs), Funnel | early warning on bad loans and leaky onboarding |
| **3. Depth** | Agents tab, cohorts/vintage, earnings, nightly snapshots for long ranges | needs history to be meaningful |

Each step ships with server integration tests on seeded data (the `seed:e2e` script already produces loans at every stage, payments, an overdue loan and a closed loan), admin widget tests, `flutter analyze` clean, and a work-log entry.

## 6. Decisions needed

1. **"Amount given"**: headline = **net paid to the customer** (recommended), with principal shown alongside?
2. **Who sees it**: admin + super admin + underwriter (recommended), or admins only?
3. **Collection efficiency definition**: collected ÷ due **in the period** (recommended), or ÷ everything overdue to date?
4. **Start with Step 1** now?
