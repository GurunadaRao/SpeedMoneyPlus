# Firestore data layer: reads, writes, cost and performance (2026-12-05)

Scope: `server/` (the only code that talks to Firestore), `functions/` (push triggers), `server/firestore.rules` and `server/firestore.indexes.json`. The three Flutter apps never read Firestore: they ship `cloud_firestore` and expose a `firestoreProvider`, but every data call goes through the REST API. So **the data layer cost is the server's cost**, and the apps matter only through how often they call it (the admin console polls every 30 s).

Method: static analysis of every service, job and listener, then a parameterised model (`docs/reports/firestore-cost-model.py`). Nothing was measured against a live project or the emulator. Treat every number as an estimate, good to about ±30 % for per-loan figures and about ±2x for the fleet figures (they depend on how often staff open screens).

## 1. Assumptions you should check

| Item | Value used | Why it matters |
| --- | --- | --- |
| Region and edition | `asia-south1`, Standard | Rates differ per region |
| Read / write / delete price | US$0.036 / 0.108 / 0.012 per 100k | **Assumed** (about 1.2x the US single-region list price). I could not retrieve the Mumbai price table. Replace the three constants in the model and every figure rescales linearly |
| FX | ₹88 per US$ | Assumed |
| Free quota | 50k reads, 20k writes, 20k deletes per day, per project | Applied to the monthly totals |
| Reference loan | 12 monthly EMIs, all paid online by UPI, one assigned field agent | |
| Staffing | 5 active admins (push fan-out), 1.5 devices per user | |
| Billing rules applied | A query costs 1 read per document returned (minimum 1 even when empty). A `count()` or `sum()` aggregation costs 1 read per 1,000 index entries (minimum 1). `offset(n)` bills the skipped documents. A TTL delete is billed as a delete | |

## 2. Reads and writes for one loan cycle (apply → disburse → 12 EMIs → close)

| Stage | Reads | Writes | Deletes | ₹ |
| --- | ---: | ---: | ---: | ---: |
| Onboarding and registration (once per customer) | 40 | 35 | 0 | 0.005 |
| Browse, quote, apply | 67 | 7 | 0 | 0.003 |
| KYC, bank, agreement, admin review | 478 | 63 | 0 | 0.021 |
| Document rendering (16 PDFs: agreement set, 12 invoices, NOC) | 16 | 48 | 0 | 0.005 |
| Disbursement (creates the 12 instalment docs) | 7 | 21 | 0 | 0.002 |
| Repayment x12 (customer views, order, settle, reminder, agent views) | 4,656 | 156 | 0 | 0.162 |
| Customer inbox opens (3 per month, 51 reads each) | 1,836 | 0 | 0 | 0.058 |
| Overdue handling and late-fee job (20 % of EMIs) | 336 | 24 | 0 | 0.013 |
| Closure | 2 | 6 | 0 | 0.001 |
| 68 notifications (doc, push receipt create and update, push fan-out reads) | 382 | 204 | 136 | 0.033 |
| TTL deletes (orders, idempotency, webhook events) | 0 | 0 | 34 | 0.000 |
| **Total** | **≈7,800** | **≈560** | **≈170** | **≈ ₹0.30** |

Reading it: **a loan costs about 30 paise of Firestore for its whole life** (about ₹0.025 per EMI). Storage adds roughly 30 KB per loan including indexes, which is under ₹0.01 per loan-year. Per-loan cost is not where the money goes (see §3).

Where the per-loan reads come from:

* **Every EMI-sensitive transaction reads the whole instalment sub-collection** (`tx.get(installmentsOf(loanId))`, `payments.service.js:83,100`, also in `lifecycle`, `adjustments`, `agent` flows). A 12-EMI loan costs 13 reads for a payment, an 18-EMI loan 19, a 24-EMI loan 25. This is correct for an allocation engine and cheap, but it is the reason repayment is 60 % of per-loan reads.
* **Agent portfolio** (`agent.service.js:50`): one query of up to 100 loans plus `getAll` of up to 100 users, so about 2 reads per assigned customer on every load. A 40-customer agent loading 5 times a day costs about 220 reads per loan-month.
* **Customer inbox** (`lib/inbox.js`): 50 documents plus a count per open.
* **Notifications are the largest source of writes** (about 36 % of writes per loan): each one is 1 document plus 2 push-receipt writes, and later 2 TTL deletes.

## 3. What actually drives the bill: fixed and fleet costs

These scale with the size of the book, the number of staff, or the clock, not with loans processed.

| # | Source | Mechanism | Reads / month (S2) |
| --- | --- | --- | ---: |
| F1 | Admin console 30 s poll | `admin_shell.dart:21,60` re-fetches overview (10 aggregations), notifications (50 docs + count), and on the Overview page also KPIs (13 queries, including every payment made today up to 5,000, `insights.service.js:89`). 120 polls per hour per open console | 9–36 M |
| F2 | Analytics overview | `analytics.service.js:91` reads **every loan** (`loans.get()`), all products, 2 periods of payments, and two collection-group scans of instalments (`:74`) on **every page load** | 33 M |
| F3 | Daily accounting snapshot | `accounting.service.js:125-133` walks every ACTIVE **and CLOSED** loan plus every instalment, each day. Closed loans never change but are re-read forever: reads grow with all loans ever made | 3.9 M |
| F4 | Document worker | `worker.js:70,102` runs 2 queries every 5 s around the clock (empty queries bill 1 read each) | 1.0 M |
| F5 | Scheduled jobs (12 of them) | Mostly 1-read polls; `dueSoonScan`, `applyLateFees` and `reconcilePayments` scale with portfolio but are bounded | 0.3 M |
| F6 | Push listener, per server instance | `pushDelivery.js:27` listens on the `notifications` collection group and `admin_inbox`; each instance reads every new notification, and re-subscribing hourly re-reads the last 15 minutes. Multiplied by the number of instances | 0.1 M per extra instance |

### Cost by scale (monthly, estimated, after free quota)

| | S1 pilot | S2 growth | S3 scale |
| --- | ---: | ---: | ---: |
| Active loans / loans ever made | 500 / 1,000 | 5,000 / 10,000 | 50,000 / 100,000 |
| New loans per month / admins online | 100 / 2 | 1,000 / 5 | 10,000 / 15 |
| Reads per month | 8 M | 78 M | 1,880 M |
| Writes per month | 0.07 M | 0.66 M | 6.6 M |
| **₹ per month** | **≈ 210** | **≈ 2,400** | **≈ 60,000** |
| ₹ per active loan per month | 0.42 | 0.48 | 1.20 |
| Per-loan transactional share of the reads | 5 % | 5 % | 2 % |
| Admin polling + analytics share of the reads | 77 % | 88 % | 96 % |

At S1 and S2 the bill is small in absolute terms. The point is the shape: **cost per loan stays flat until staff dashboards and whole-book scans start to dominate, and then it grows faster than the book** (S3 is 1.20 ₹/loan/month, 2.5x S2). At 100,000 loans, roughly 95 % of the bill is the admin console polling and the analytics page, and neither earns any revenue. That is the part worth fixing, and the fixes below are cheap.

## 4. Findings, ranked

### P1: fix before any scale

1. **Analytics reads the entire loan table on every page load** (`insights/analytics.service.js:91`, `:74`). One load is about 3,000 reads at 1,000 loans and 300,000 at 100,000, and its latency grows with the same number. Its own comment already says it. Fix: a nightly `analytics_daily/{date}` roll-up written by the existing `accountingSnapshot` job, read for past days; query only today live.
2. **Admin 30-second polling** (`admin_shell.dart:21`). It runs whenever the console is open, including overnight and in background tabs. Fix: poll every 120–300 s, pause when the tab is hidden, and move the unread and queue counts to **one maintained counter document** (`ops_counters/main`, updated in the same transactions that already change the status) so a poll is 1 read instead of 60–260.
3. **KPI "today's payments" pulls up to 5,000 documents** (`insights.service.js:89`) to sum a number. Replace with `sum()` and `count()` aggregations, or a per-day counter document.
4. **Daily accounting snapshot re-reads closed loans forever** (`accounting.service.js:125`). Closed loans are immutable: write their classification once at closure, and snapshot only ACTIVE loans. Reads then follow the live book, not history. Also page with `startAfter` is already correct; keep it.

### P2: correctness and efficiency

5. **`dueSoonScan` starves loans after the first 200** (`loans/jobs.js:42`). It reads `limit(200)` of loans inside the 3-day window in a fixed order and skips the already-reminded ones **after** paying for the read, so once more than 200 loans are in the window the later ones are reminded late or not at all, and the same 200 are re-read every hour. Same pattern in `markOverdue` and `reviewSlaScan`, which are safe only because they flip the filtered field. Fix: filter on `dueReminderFor != nextDueDate` through a marker field you can query, or page with `startAfter`.
6. **`pushTokens.register` bills skipped documents** (`lib/pushTokens.js:22`): `offset(10)` charges for each skipped document on every registration. Use a `limit(11)` ordered query or keep a counter.
7. **Admin push fan-out reads one token collection per admin for every admin notification** (`notifications/push.js:122`): about A + A x devices reads, so 14 reads per admin notification with 5 admins, 60 with 20. Admin notifications are the most frequent kind at review time. Fix: a small `admin_push_targets` document (or cache the recipient list for 60 s).
8. **Public, identical-for-everyone reads are not cached**: live products (`products.service.js:120`), banners (`banners.service.js:123`) and the product list inside quote. A home screen open is about 13 reads for content that changes a few times a month. Fix: a 60 s in-memory cache on the server (the `ops` module already does this for `app_config/main`) plus `Cache-Control` on `/api/banners` and `/api/loans/products`.
9. **Agent portfolio does a second pass for user names** (`agent.service.js:52`). Denormalise `borrowerName` and masked phone onto the loan at KYC time and drop the `getAll`; that halves the agent's read cost.
10. **Admin per-request guard reads `admins/{uid}` / `agents/{uid}` on every call** (`middleware/auth.js`, noted in the code as a `ponytail`). A 30-second in-memory cache keyed by uid cuts about 1 read per request and still honours suspension within 30 s (Auth `checkRevoked` stays on).
11. **Notifications are written to and listened on three places** (customer sub-collection, agent sub-collection, shared `admin_inbox`) and both the API server **and** `functions/` can deliver them. The `push_receipts` guard makes it safe, but each duplicate trigger still costs a failed `create`. Run one delivery path in production, not both.

### P3: structure and hygiene

12. **Hot single documents.** `app_config/main` (cached 20 s per instance, fine), `agents/{id}.cashInHandPaise` (atomic `increment`, fine). Nothing writes the same document more than about once a second, so the 1 write/second/document soft limit is not at risk.
13. **No unbounded fan-out writes on a single transaction.** The largest is restructure or disbursement (12–40 instalment documents, under the 500 limit).
14. **114 composite indexes** (`firestore.indexes.json`). Every write pays per index entry in storage and write latency, though not in the write count. The `profile_edit_requests` group alone has six; audit that each is used by a live query.
15. **TTL is in place** for notifications (90 d), receipts (30 d), idempotency (1 d), orders (7 d), webhooks (90 d), sessions. TTL deletes are billed, so keep the windows short. `audit_events` has no TTL by design (compliance), and is the collection that will dominate storage; plan an export to cold storage (BigQuery or GCS) at 12–24 months.
16. **Rules** (`firestore.rules`) deny everything except an owner reading their own `users/*`, notifications and a few more; every write is server-side. That is the right posture and it also means no client listener can ever run up reads. Keep it.
17. **Missing observability for cost** (module K12 "Cost monitoring" is still open in `docs/complete-module-inventory.md`). Add a per-route counter of reads (the Admin SDK exposes `readTime` and document counts), a GCP budget alert at 50 / 80 / 100 %, and a daily `usage` log line.

## 5. Recommended order of work

| Order | Change | Effort | Reads saved at S2 |
| --- | --- | --- | --- |
| 1 | Poll 30 s → 180 s and pause when hidden | 0.5 day | ~80 % of F1 |
| 2 | Counter document for admin overview and unread | 1–2 days | ~90 % of the rest of F1 |
| 3 | Analytics roll-up | 2 days | ~95 % of F2 |
| 4 | Snapshot only ACTIVE loans | 0.5 day | ~50 % of F3 (more every year) |
| 5 | KPI aggregations instead of 5,000-doc pull | 0.5 day | ~10 % of F1 |
| 6 | `dueSoonScan` marker query | 0.5 day | correctness fix |
| 7 | Cache products, banners, admin guard | 1 day | ~10 % of per-loan reads |

Together items 1–5 cut about 85–90 % of S2 reads and bring S3 from about ₹60,000 to under ₹8,000 a month.

## 6. How to verify these numbers

1. Run the integration suite against the emulator with `FIRESTORE_EMULATOR_HOST` and a request-level read counter (wrap `db()` in a tiny proxy, or use the emulator's request log), then compare per-stage counts with §2.
2. After go-live, read the real figures from Cloud Monitoring (`firestore.googleapis.com/document/read_count`, `write_count`, `delete_count`) and split by route with the counter from item 17.
3. Set the GCP budget alert before the production switch (`docs/production-readiness-plan.md`).
