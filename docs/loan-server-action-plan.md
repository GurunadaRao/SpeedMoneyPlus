# SpeedMoney — Loan Lifecycle: Server Action Plan

**Scope:** `server/` only. Flutter apps are connected after the whole flow is proven at API level.
**Source of truth for pricing:** the interest tables supplied by the business (§2). Everything else (states, collections, endpoints) is derived here, not copied from the prototype report.
**Principles:** SOLID, integer-paise money, server-authoritative, deny-by-default security, every phase ships with its tests.

---

## 1. Core idea (extracted from the prototype report)

1. Admin publishes **loan products** (amount rules + tenure tiers with a rate each).
2. A customer who finished onboarding **applies** (amount, tenure tier, income/employment, nominee, optional OTP-verified referral). One open loan per customer.
3. An admin **reviews**: can send specific items back (documents, bank, nominee) for correction, approves, or rejects.
4. Customer provides **bank details**; admin verifies them.
5. Customer reads the **Key Facts Statement** (terms, schedule, APR) and **e-signs** with an OTP; terms are frozen.
6. Admin **disburses** (two people involved) and records the bank UTR.
7. Customer repays **instalments** (online, cash via field agent, or admin-recorded). Payments go to the oldest dues first. When all are paid the loan **closes** and the customer may apply again.

---

## 2. Pricing rule (verified from the pasted tables)

The tables use a **total flat rate on principal for the whole tenure** — not a per-annum rate:

```
interest      = principal × totalFlatRate%
totalPayable  = principal + interest
instalment    = totalPayable ÷ number of instalments
```

| Tenure | Total flat rate | Example ₹10,000 | Same as per-annum |
|---|---|---|---|
| 6 months | 30% | interest ₹3,000 · total ₹13,000 · EMI ₹2,166.67 | 60% p.a. |
| 12 months | 36% | interest ₹3,600 · total ₹13,600 · EMI ₹1,133.33 | 36% p.a. |

I recomputed all 20 rows (10 amounts × 2 tenures) and every one is internally consistent. A 3-month table was not in the image (the headings read "3." and "2.", so there is probably a "1.").

**Correction to my earlier review:** I called the prototype report's example (₹3,000 interest for ₹10,000 at 30%/6 months) wrong. It matches your table. The report's *formula* (annual rate × months/12) was the wrong part. Our engine uses the table's rule: the rate is per tenure tier and is **not** scaled by months.

**Rounding.** All money is integer paise. Interest = `principalPaise × rateBps / 10,000` (rate stored in basis points, 30% = 3000), rounded half-up. Instalments: `floor(total / n)`, and the leftover paise go one each to the first instalments, so the schedule sums to the total exactly. Example: ₹13,000 / 6 = 4 × ₹2,166.67 + 2 × ₹2,166.66. The table shows ₹2,166.67 because it displays the rounded average.

**APR.** The engine computes APR from the real cash flows (IRR) and shows it in the quote and the KFS. For the table rows it comes out near 97% (6 months/30%) and near 61% (12 months/36%). RBI digital-lending rules require APR disclosure in the KFS, so it is not optional; the lender entity (NBFC/bank or partner) is a business question outside this plan.

**Flexibility built in** (no code change to add a new product):
- Tiers are data: `{ tenureMonths, flatRateBps, frequencies[] }`, so adding "3 months @ x%" is an admin action.
- Frequency per product: `monthly` or `biweekly` (biweekly = 2 × months instalments, same total).
- **Charges are admin-configurable data in Firestore, never hardcoded.** Launch values: **Platform charge ₹500** and **Service charge ₹50** (both fixed amounts). Each charge is `{ code, label, type: fixed | percent, value, active }`, so an admin can change a value, add a charge, or switch one off. Admins can also override a charge per product (the product lists which charge codes apply).
- **How charges work:** interest is always on the sanctioned principal. Charges are **deducted from the amount paid out**: net disbursal = principal − charges (₹10,000 loan → ₹9,450 paid out; repayable ₹13,000 at 30%/6 months). They appear in the quote and the KFS and are **included in the APR** (computed on the net amount, so the APR is higher than the table-only figure).
- **Frozen at apply and again at e-sign:** a later change to a charge never alters an existing loan. The quote carries a charge snapshot; the KFS freezes it.
- Guard: an admin cannot save charges that reach a product's minimum loan amount (net disbursal must stay positive and above a configured floor).
- Late fee: off by default, configurable later.

---

## 3. Loan state model (own derivation)

One status plus a small checklist, so new checks can be added without new states.

```
UNDER_REVIEW ──approve──▶ APPROVED ──disburse──▶ ACTIVE ──all paid──▶ CLOSED
   │  ▲  (return/resubmit loops here)   │
   │  └─ changes requested / resubmitted │
   ├──reject──▶ REJECTED                 └──reject (before signing)──▶ REJECTED
   └──customer withdraws (before disbursal)──▶ CANCELLED
```

- `checklist`: `kycVerified`, `bankVerified`, `agreementSigned`; `openReturns[]` (items sent back).
- **Approve** requires `kycVerified` and no open returns. **Disburse** requires `kycVerified`, `bankVerified`, `agreementSigned`.
- **Overdue** is computed from the schedule and due dates, never stored as a status.
- Terminal: `CLOSED`, `REJECTED`, `CANCELLED`. They release the customer's lock.
- Every transition is one place (a transition table), runs in a Firestore transaction, bumps `version`, and writes an audit event.

---

## 4. Data collections (derived)

All are server-only: Firestore rules deny every client read and write. Customers and admins use the API, which returns allow-listed DTOs (see §6).

| Collection | Holds |
|---|---|
| `loan_products/{id}` | amount rules, tiers (rate set by the admin per product), frequencies, applicable charge codes, status, `isLive` |
| `loan_charges/{code}` | admin-editable charge definitions (`platform_charge` ₹500, `service_charge` ₹50 at launch), `active`, audit of who changed them |
| `loans/{loanId}` | uid, product snapshot, frozen quote, status, checklist, nominee, referral, employment, `version`, timestamps |
| `loan_pii/{loanId}` | encrypted Aadhaar/PAN/bank fields (+ masked/last-4 copies live on `loans`) |
| `loan_documents/{id}` | kind, storage reference, sha256, mime, size, state (`submitted`/`returned`/`accepted`) |
| `loan_agreements/{loanId}` | KFS snapshot (terms, schedule, APR), canonical hash, consent + e-sign record |
| `loan_schedules/{loanId}/installments/{n}` | due date, amounts due/paid, status |
| `loan_payments/{paymentId}` | append-only ledger: amount, channel, allocation, reference, recordedBy |
| `lending_profiles/{uid}` | open-loan lock (`activeLoanId`), rejection count, `cooldownUntil` |
| `referrals/{id}` | referrer phone, verification state/proof hash, link to loan |
| `payment_orders`, `webhook_events` | gateway orders and replay-protected webhook log |
| `loan_timeline/{loanId}/events` | customer-safe status history (no internal notes) |

Reused: `audit_events`, `idempotency`, `users/{uid}/notifications`, `admin_inbox`, the jobs runner, the MSG91 proof verifier.

---

## 5. API surface (planned)

**Customer** (`verifyCustomerAuth`, scoped by token uid, never by a uid in the body)
`GET /api/loans/products` · `POST /api/loans/quote` · `POST /api/referrals/start|verify` · `POST /api/loans` (apply) · `GET /api/loans/current` · `GET /api/loans/:id` · `POST /api/loans/:id/cancel` · `POST /api/loans/:id/uploads/sign` · `POST /api/loans/:id/documents` · `POST /api/loans/:id/resubmit` · `POST /api/loans/:id/bank` · `GET /api/loans/:id/kfs` · `POST /api/loans/:id/esign/start|verify` · `GET /api/loans/:id/schedule` · `POST /api/loans/:id/payments/order` · `POST /api/payments/webhook`

**Admin** (`verifyAdminAuth` + permission per route)
`/api/admin/loan-products` (CRUD) · `/api/admin/loan-charges` (list, create, update, deactivate) · `GET /api/admin/loans` · `GET /api/admin/loans/:id` · `POST …/return` · `POST …/clear-return` · `POST …/approve` · `POST …/reject` · `POST …/verify-bank` · `POST …/disbursement/start|confirm` · `POST …/payments` (manual record) · `POST …/payments/:id/reverse`

**Agent** (`verifyAgentAuth`, new role)
`GET /api/agent/portfolio` · `POST /api/agent/payments/cash` · `POST /api/agent/handovers`

All POSTs require an `Idempotency-Key`. Money fields are integer paise (`*Paise`).

---

## 6. Security model (applies to every phase)

**Authorization**
- Roles: `customer`, `agent` (new), admin roles `underwriter`, `admin`, `super_admin`. A route lists the permission it needs; a table maps role → permissions. Deny by default.
- Ownership: every customer query is scoped by the token uid. A customer asking for another customer's loan gets `404`, not `403`, so ids can't be probed.
- **Maker-checker:** the admin who starts a disbursement cannot confirm it; the admin who verifies bank details cannot confirm the same loan's disbursement.

**Data protection (no leaks)**
- DTO allow-lists: responses are built field by field, never by returning a Firestore document. A test fails if a response contains a field not on the list.
- PII (Aadhaar, PAN, bank account) is encrypted with AES-256-GCM using a per-record data key wrapped by a master key from the environment or Secret Manager. **Decision: full Aadhaar and PAN numbers are stored** (encrypted, in `loan_pii` only). Because this is the highest-risk data in the system, it gets extra controls:
  - Decrypted values never leave `loan_pii` except to an admin with the `pii.read` permission (underwriter and above), one loan at a time, and each read is an audit event.
  - Customers and all lists/queues see only masked values (`XXXX XXXX 1234`). Full numbers are never in logs, notifications, error bodies, exports or Firestore documents other than `loan_pii`.
  - Master key lives outside Firestore and outside the repo, with a rotation procedure and a key-version field on every record.
  - Retention: full numbers are deleted (crypto-shredded) a set period after the loan is closed or rejected; the period is a config value.
  - Legal note: the Aadhaar Act and DPDP rules restrict storing full Aadhaar numbers, so confirm with your compliance advisor. The design keeps this a one-line switch to last-4 only.
- Every admin view of decrypted PII is itself an audit event (who, which loan, when).
- Logs, audit `meta`, notifications and error bodies never contain PII. A redaction helper plus a test that greps outputs for seeded fake PII.
- Documents are stored as private objects. Access is through short-lived signed URLs, issued only to the owner or an authorized admin, and logged. No public URLs.
- Secrets only from the environment. Confirm `serviceAccountKey.json` and `.env` are git-ignored before any `git init` or push.

**Abuse and integrity**
- Strict Zod schemas that reject unknown keys (blocks mass assignment, e.g. a client sending `status`).
- Optimistic concurrency (`version`) on all mutable loan documents; transactions for every multi-document change.
- Idempotency on every POST; replays return the original response; payload mismatch for a reused key is rejected.
- Rate limits per route group, plus per-user caps on OTP sends (referral numbers are third parties, so SMS-spam protection matters).
- Webhooks: raw-body HMAC with constant-time compare, timestamp window, event-id replay table. The webhook route is mounted before `express.json()`.
- Money invariants are checked in code and tests: `sum(instalments) = totalPayable`; `sum(payment allocations) = payment amount`; paid never exceeds due.

---

## 7. Testing strategy

| Layer | Tool | Runs |
|---|---|---|
| Unit (pure logic: finance, FSM, validators, DTOs) | `node --test` | `npm test`, no emulator |
| Integration (HTTP + Firestore + Auth emulators) | `node --test` | `npm run test:emu` |
| Rules tests (every new collection denies clients) | `@firebase/rules-unit-testing` | `npm run test:emu` |
| Golden fixtures | the 20 table rows as JSON | unit |
| Randomized property tests | seeded PRNG loops (no new dependency) | unit |
| Security tests | IDOR, role escalation, mass assignment, replay, leak scan | emulator |
| Concurrency tests | parallel submits, parallel payments | emulator |
| Full journey E2E | apply → close, plus reject, return loop, partial pay | emulator |

Gates: finance module 100% line and branch coverage; no phase is "done" until `npm test` and `npm run test:emu` pass and its exit criteria are met. Tests live beside the existing ones in `server/test/`.

---

## 8. Phased plan

Each phase: **Build → Tests → Exit criteria.** Code goes under `server/src/loans/` (and `server/src/finance/`, `server/src/security/`), following the existing layout. Reuse what exists (`AppError`, `audit`, `notify`, jobs, MSG91 proof verifier); the idempotency helper currently lives inside onboarding, so it is moved to a shared lib in Phase 1.

### Phase 0 — Lock the spec (no code)
- Confirm the open questions in §9; write the golden fixtures from the tables.
- **Exit:** answers recorded in this file; fixtures committed.

### Phase 1 — Finance core (pure, no I/O) *(DONE 2026-12-01: 13 tests, all 20 table rows match)*
- **Build:** `money` (paise, parsing, formatting), `pricing` (interest, total, instalment split), `schedule` (monthly and biweekly dates with month-end clamping), `apr` (IRR), `allocation` (oldest-first, partial, overpay rejection).
- **Tests:** all 20 golden rows; exact-sum property over thousands of random principal/rate/tenure combinations; rounding edge cases (1 paise remainders); biweekly; Feb 29/30/31 dates; allocation with partial and multi-instalment payments; APR against known values.
- **Exit:** 100% coverage of `finance/`; zero floating-point money anywhere.

### Phase 2 — Security and platform foundations *(DONE 2026-12-02: 48 unit tests, 250 emulator tests green)*
- **Build:** shared idempotency lib (extracted from onboarding), permission table and `requirePermission`, `verifyAgentAuth`, PII encryption service with a key-provider interface (env key now, KMS later), DTO serializer helpers, log/audit redaction, strict-schema Zod helper, generic versioned-transition repository helper, new rules and indexes.
- **Tests:** encrypt/decrypt round trip and tamper detection; wrong-key failure; permission matrix; redaction; unknown-key rejection; rules deny all client access to every new collection.
- **Exit:** existing 80 tests still green; no new route can be added without declaring a permission.

### Phase 3 — Loan products *(DONE 2026-12-02)*
- **Build:** admin CRUD with validation (amount rules, tiers sorted and unique, rate > 0, applicable charge codes exist), publish/unpublish, soft-delete only; **admin charge configuration** (`loan_charges`: create, update value, deactivate; seeded with platform ₹500 and service ₹50; every change audited; charges must stay below every product's minimum amount); customer list (live products only); product and charge snapshot helper.
- **Tests:** validation matrix; customers never see draft/inactive; underwriter cannot edit products or charges (permission); snapshot immutability when a product or charge is later edited; charge update that would exceed a product minimum is rejected; deactivated charge no longer appears in new quotes but stays on existing loans.
- **Exit:** products can be created and listed; quote inputs available.

### Phase 4 — Quote and application *(DONE 2026-12-02)*
- **Build:** `POST /quote` (pricing + charges + net disbursal + APR from the product tier and the current active charges), eligibility checks (onboarding complete, min income, no open loan, reapply cooldown and attempt cap), referral start/verify (reuses the MSG91 verifier, own throttles), nominee validation (phones distinct from applicant and referrer), `POST /loans` transaction (loan + lock + referral link + audit + notification to admins).
- **Tests:** quote equals the golden rows; second apply → `409`; 20 parallel applies create exactly one loan; tampered amount or tier rejected; referral reuse, expiry and wrong OTP; phone-distinctness; idempotent replay.
- **Exit:** a customer can apply end-to-end over HTTP; the frozen quote is stored.

### Phase 5 — Documents and KYC storage *(DONE 2026-12-02)*
- **Build:** `FileStore` interface (in-memory fake for tests, real adapter behind it), signed-upload issuance, document registration (type/size/mime checks, server-computed sha256), encrypted KYC/bank fields, masked values on the loan.
- **Tests:** oversize/wrong mime rejected; another customer's loan → `404`; signed URL expiry; responses contain only masked values; PII scan of logs and audit.
- **Exit:** documents and KYC data can be submitted and read back safely by their owner and by authorized admins (with audit).
- **Decision:** which storage vendor backs the interface (Firebase Storage, Cloudinary, or S3). The interface keeps this choice open.

### Phase 6 — Review, returns, approve, reject *(DONE 2026-12-02)*
- **Build:** admin queue (filters, pagination), loan detail view (audited PII view), return/clear/resubmit with `expectedVersion`, server-side hash check against the returned asset, approve (needs KYC verified, no open returns), reject (mandatory remarks, cooldown and attempt counters, lock release), customer cancel.
- **Tests:** FSM table (every legal and illegal transition); stale-version resubmit rejected; same file resubmitted rejected; reject without remarks rejected; cooldown and attempt cap; underwriter vs admin permissions; return notifications are PII-free.
- **Exit:** the full review loop works, including repeated returns.

### Phase 7 — Bank details and e-sign *(DONE 2026-12-02)*
- **Build:** bank submission (IFSC format, account encrypted, last 4 stored), bank return/verify via the same return engine, `BankVerifier` interface (manual now, penny-drop later), KFS generation (frozen terms + schedule preview + APR + nominee + referral, canonical JSON hash), OTP e-sign (reuses proof service), `agreementSigned` flag, PDF rendering behind an interface (JSON snapshot is the legal record for now).
- **Tests:** KFS numbers equal the frozen quote; any later product edit leaves the KFS unchanged; wrong/expired OTP; signing twice is idempotent; hash changes if any field changes.
- **Exit:** a signed agreement exists with a verifiable hash.

### Phase 8 — Disbursement *(DONE 2026-12-02)*
- **Build:** start (checks all three checklist flags), confirm (different admin; UTR unique across all loans; net amount = principal − frozen charges, must equal the KFS net amount; proof reference), generate the installment schedule from the actual disbursal date in the same transaction, status → `ACTIVE`, notifications.
- **Tests:** missing prerequisite blocked; same admin cannot confirm; duplicate UTR rejected; schedule dates and sums correct; double-confirm idempotent; failure mid-transaction leaves no partial state.
- **Exit:** disbursed loans have a stored, correct schedule.

### Phase 9 — Repayment, ledger and closure *(DONE 2026-12-02)*
- **Build:** `PaymentGateway` interface (fake for tests, real adapter later), order creation (server computes the amount), webhook (raw-body HMAC, replay table), agent cash and handover recording, admin manual payment and reversal, oldest-first allocation, partial payments, overpayment rejection, receipts, closure and lock release.
- **Tests:** webhook with bad signature/old timestamp/replayed id; allocation property tests; 10 parallel payments never over-allocate; reversal restores dues; last payment closes the loan and frees the lock; agent cannot record for loans outside their portfolio.
- **Exit:** a loan can be repaid in any mix of channels and closes exactly when fully paid.

### Phase 10 — Jobs and notifications *(DONE 2026-12-02)*
- **Build:** overdue scan (mark overdue, notify), review-SLA scan, returned-asset cleanup retry queue, unattached-referral purge, retention/TTL fields; all through the existing jobs runner and Cloud Scheduler endpoint.
- **Tests:** each job with fake clock; idempotent reruns; no PII in payloads.
- **Exit:** background jobs verified on the emulator.

### Phase 11 — Hardening and full-journey acceptance *(DONE 2026-12-02 — 377 emulator tests + 64 unit tests green; see [loan-server-reference.md](loan-server-reference.md))*
- **Build:** end-to-end suites (happy path, rejection and reapply, return loop, partial payments, biweekly, agent cash, reversal), automated security sweep (every route has auth + permission + rate limit + idempotency where applicable; every response passes the leak scanner), dependency audit (`npm audit`), OpenAPI document for the client team, runbook for secrets and key rotation.
- **Exit:** all suites green; checklist signed off; API contract published. Then the Flutter work starts.

---

## 9. Open questions (defaults chosen so work isn't blocked)

| # | Question | Default used |
|---|---|---|
| 1 | Rate for the 3-month tier | **Decided:** the admin sets rates per product when creating it; nothing is seeded |
| 2 | Charges | **Decided:** platform ₹500 + service ₹50, deducted from the payout, stored in Firestore, admin-editable |
| 3 | Late fee / penal charges | None; field reserved |
| 4 | Store full Aadhaar? | **Decided:** yes, full numbers, encrypted with the extra controls in §6 |
| 4a | Are the charges fixed amounts for every loan size, and is GST charged on them? | Fixed amounts; no GST added (the `percent` type is supported if this changes) |
| 5 | File storage vendor | Interface now, pick in Phase 5 |
| 6 | Online payment gateway | Interface + fake now, Razorpay adapter later |
| 7 | First due date | One period after the disbursal date |
| 8 | Biweekly spacing | Every 15 days |
| 9 | Reapply after rejection | 30-day cooldown, max 3 attempts (from the report) |
| 10 | Lender entity and RBI digital-lending obligations | Business/compliance decision, outside this plan |
