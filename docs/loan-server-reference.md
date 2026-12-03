# Loan Lifecycle — Server Reference & Runbook

Status: **server side complete and tested** (Phases 0–11 of [loan-server-action-plan.md](loan-server-action-plan.md)). This document is the contract for the client apps and the checklist for operating the server.

---

## 1. Conventions

| Topic | Rule |
|---|---|
| Money | Integer **paise** in every field named `*Paise`. Never floats. ₹10,000 = `1000000`. |
| Rates | Basis points (`flatRateBps`); 30% = `3000`. The rate is the **total** flat rate for the whole tenure. |
| Dates | Due dates are `YYYY-MM-DD` in India time (IST). Timestamps are ISO-8601 UTC strings. |
| Auth | `Authorization: Bearer <Firebase ID token>`. Customers, admins and agents are different roles; a token of one role is refused (`403`) on another's routes. |
| Idempotency | Send `Idempotency-Key` (8–100 chars `A-Za-z0-9_-`) on POSTs that create or move something. Same key + same body replays the first answer; same key + different body → `422 IDEMPOTENCY_KEY_REUSED`. **Required:** apply, product create, agent cash. |
| Errors | `{ "error": { "code": "…" } }`. `400 VALIDATION_ERROR` (bad shape, unknown fields), `401`, `403 FORBIDDEN`, `404 NOT_FOUND` (also for someone else's record), `409` (state conflict), `422` (business rule), `429`. Stable `code`s — branch on them, not on text. |
| Caching | Every `/api` response is `Cache-Control: no-store`. |
| Strictness | Request bodies reject unknown fields. Client-supplied owner ids are never trusted; the owner is always the token's uid. |
| Optimistic locking | Loans carry `version`. Resubmitting returned items must quote the current `version` (`409 VERSION_CONFLICT` otherwise). |

## 2. Loan states

```
UNDER_REVIEW ──approve──▶ APPROVED ──disburse──▶ ACTIVE ──last paisa──▶ CLOSED
     │   (return ↔ resubmit)   │                    ▲ (reversal of the closing payment reopens)
     ├──reject──▶ REJECTED     ├──reject──▶ REJECTED
     └──cancel──▶ CANCELLED    └──cancel (before signing)──▶ CANCELLED
```

`checklist`: `documentsSubmitted`, `kycVerified`, `bankSubmitted`, `bankVerified`, `agreementSigned`. Disbursement needs `kycVerified`, `bankVerified`, `agreementSigned` and no open returns. "Overdue" is `summary.overdue`, derived from the schedule.

To apply, a customer must have finished onboarding and be aged 21–80 on the apply date, from the onboarding date of birth (`403 AGE_NOT_ELIGIBLE` otherwise). There is no separate biodata step. A customer has **one open loan** at a time (`UNDER_REVIEW`, `APPROVED`, `ACTIVE`). A rejection starts a 30-day cool-down; three rejections block applying until an admin resets it.

## 3. Endpoints

### Customer (`/api/loans`, `/api/referrals`)
| Method | Path | Purpose |
|---|---|---|
| GET | `/api/loans/products` | live products (no internal fields); `amountChipsPaise` = sorted quick-pick amounts (may be empty; any step between min and max is still allowed) |
| POST | `/api/loans/quote` | price a request: interest, total, instalments, charges, **net payout**, APR |
| POST | `/api/referrals/start` · `/resend` · `/verify` | OTP-verify a referrer's phone before applying |
| POST | `/api/loans` | apply (**Idempotency-Key required**); creates the loan, takes the lock, freezes the quote |
| GET | `/api/loans` · `/api/loans/:loanId` · `/:loanId/timeline` | own loans (masked identifiers only) |
| POST | `/api/loans/:loanId/cancel` | withdraw before signing |
| POST | `/api/loans/:loanId/uploads/sign` | signed upload URL for one document (server-chosen name) |
| POST | `/api/loans/:loanId/kyc` | Aadhaar, PAN + documents (`aadhaar pan selfie signature [asset]`) |
| POST | `/api/loans/:loanId/resubmit` | correct returned items (`expectedVersion` required) |
| POST | `/api/loans/:loanId/bank` | account holder, account number, IFSC (after approval) |
| GET | `/api/loans/:loanId/kfs` | Key Facts Statement + `kfsHash` |
| POST | `/api/loans/:loanId/esign/start` · `/esign/verify` | OTP e-sign of that exact `kfsHash` |
| GET | `/api/loans/:loanId/schedule` · `/payments` | instalments and receipts |
| POST | `/api/loans/:loanId/payments/order` | online payment order (amount defaults to what is due next) |

### Staff (`/api/admin`, permission in the last column)
| Method | Path | Permission |
|---|---|---|
| GET/PUT | `/loan-charges`, `/loan-charges/:code` | `products.read` / `charges.write` |
| GET/POST/PUT | `/loan-products`, `/loan-products/:id` | `products.read` / `products.write` |
| GET | `/loans`, `/loans/:id` (masked; the detail view includes `applicant`, the borrower's biodata read live from their onboarding profile) | `loans.read` |
| POST | `/loans/:id/return`, `/clear-return` | `loans.review` |
| POST | `/loans/:id/approve`, `/reject` | `loans.decide` |
| POST | `/loans/:id/verify-bank` | `bank.verify` |
| POST | `/loans/:id/disbursement/start`, `/confirm` | `loans.disburse` (two different people) |
| GET | `/loans/:id/payments` | `loans.read` |
| POST | `/loans/:id/payments`, `/loans/:id/assign-agent`, `/handovers/:handoverId/confirm` | `payments.record` |
| POST | `/payments/:paymentId/reverse` | `payments.reverse` |
| POST | `/customers/:uid/lending-reset` | `lending.reset` |
| GET | `/loans/:id/pii`, `/loans/:id/documents/:docId/url` | `pii.read` (**audited before data is returned**) |

Roles → permissions are in `server/src/security/permissions.js` (`support` read-only; `underwriter` reviews, approves, verifies bank, views PII; `admin` + `super_admin` also manage products/charges, disburse, record and reverse payments).

### Agents (`/api/agent`)
`GET /portfolio` · `POST /payments/cash` (**Idempotency-Key required**) · `POST /handovers`. An agent only sees and collects on loans assigned to them.

### Gateway callback
`POST /api/payments/webhook` — no bearer token; authenticated by the HMAC-SHA256 signature over the raw body (`x-razorpay-signature`) and processed once per `x-razorpay-event-id`.

## 4. Pricing (from the business tables)

`interest = principal × flatRate`, `total = principal + interest`, instalments = `total ÷ n` with leftover paise given one each to the first instalments (so the schedule sums exactly). ₹10,000 @ 30% / 6 months → ₹3,000 interest, ₹13,000 total, 4 × ₹2,166.67 + 2 × ₹2,166.66. **Charges** (platform ₹500, service ₹50 at launch — editable in Firestore through the admin API) are **deducted from the payout**: net = principal − charges, and the APR is computed on the net amount. A loan's quote and charges are frozen at apply; later product/charge edits never change it.

## 5. Data protection

* Aadhaar, PAN and bank account numbers are stored **only** in `loan_pii/{loanId}`, as AES-256-GCM envelope-encrypted tokens bound to their record and field. Everything else carries masked values (last four).
* Full values leave the server only through `GET /api/admin/loans/:id/pii` (and only for `pii.read`), after an audit record is written. Document links are 120-second signed URLs, also audited.
* Audit records, notifications, timelines, logs and error bodies contain no identifiers (tests scan every document in the database for the plaintext).
* Retention: `piiRetentionDays` (default 90) after a loan is closed/rejected/cancelled, the `purgePii` job deletes the encrypted identifiers and queues the document files for deletion.
* All loan collections are closed to every client (`firestore.rules` deny-by-default; rules tests cover each); only the server's Admin SDK reads or writes them.

## 6. Operations runbook

### Environment (production)
| Variable | Notes |
|---|---|
| `NODE_ENV=production` | enables the guards below |
| `PII_KEYS`, `PII_ACTIVE_KEY` | master keys, e.g. `{"1":"<base64 32 bytes>"}` and `1`. **Required.** From the host's secret store, never from the repo. Losing a key makes its records unreadable — back it up. |
| `FILE_STORE=firebase`, `FIREBASE_STORAGE_BUCKET` | required (the in-memory store is refused). Keep the bucket private; uploads/downloads use signed URLs only. |
| `PAYMENT_GATEWAY=razorpay`, `RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET`, `RAZORPAY_WEBHOOK_SECRET` (≥16 chars) | required. Point Razorpay's webhook at `/api/payments/webhook` for `payment.captured`. |
| `MSG91_*` | OTP (referral and e-sign use the same widget as login) |
| `JOBS_SECRET` (≥32 chars) | enables the scheduler endpoint (leave `ENABLE_JOBS` unset) |
| `ALLOW_DEV_OTP_BYPASS`, `DEV_RELAX_LIMITS` | must be unset |

The server refuses to start in production when a required setting is missing or a dev-only one (memory store, fake gateway) is selected.

### Before first deploy
1. `firebase deploy --only firestore:indexes` (new composite indexes + TTL policies on `referrals`, `payment_orders`, `webhook_events`). **Deploying `firestore.rules` replaces the whole database's rules** — merge with any other app's rules first.
2. Create staff: `npm run admin:create -- --email … --name … --role underwriter|admin|support|super_admin`. Roles that disburse need **three different people** (starter, confirmer, bank verifier).
3. Create agents: an `agents/{uid}` document `{ agentId, name, status: 'active' }` and a Firebase user whose custom claim is `role: 'agent'`.
4. Charges are seeded on first use (platform ₹500, service ₹50); change them with `PUT /api/admin/loan-charges/:code`.

### Scheduled jobs (Cloud Scheduler → `POST https://<host>/internal/jobs/<name>`, header `X-Job-Secret`)
| Job | Schedule | Does |
|---|---|---|
| `markOverdue` | hourly | flags loans past their due date, one reminder each |
| `reviewSlaScan` | hourly | one admin-inbox alert for applications waiting > 48 h |
| `purgeFiles` | every 15 min | deletes replaced/purged document files; retries, then alerts after 10 failures |
| `purgePii` | daily | retention purge of encrypted identifiers |
| `expireGrants`, `expireStalePending`, `abandonSessions` | existing | profile-edit and onboarding housekeeping |

```bash
gcloud scheduler jobs create http speedmoney-mark-overdue --location=<region> --schedule="5 * * * *" \
  --uri="https://<host>/internal/jobs/markOverdue" --http-method=POST --headers="X-Job-Secret=<JOBS_SECRET>"
# repeat for reviewSlaScan ("10 * * * *"), purgeFiles ("*/15 * * * *"), purgePii ("0 3 * * *")
```

### Rotating the PII master key
1. Add a new version to `PII_KEYS` (keep the old one) and set `PII_ACTIVE_KEY` to it; deploy.
2. `npm run pii:rotate -- --dry-run`, then `npm run pii:rotate` (re-encrypts every record; prints counts only).
3. When the report shows nothing left on the old version, remove the old key.

### Watching for trouble
* **Admin inbox** items of type `payment_needs_review` (a gateway payment that could not be applied — likely needs a refund), `file_purge_failed`, `review_sla_breached`.
* `audit_events` is append-only: `pii_viewed`, `document_viewed`, `disbursement_*`, `payment_*`, `lending_reset`.
* 5xx responses are logged with identifiers redacted.

## 7. Verification

* `npm test` — 64 unit tests (finance tables, validators, masks, state table, gateway signature, permission matrix, route-security scan, production guards).
* `npm run test:emu` — **377 tests** on the Firebase emulators: every phase, rules tests for all loan collections, concurrency (parallel apply, approve, confirm, payments, webhooks), the full journey with a database-wide leak scan, and a zero-5xx check.
* `npm audit --omit=dev` — 0 vulnerabilities.

## 8. Assumptions to confirm (policy values in `server/src/config/index.js`)
Minimum income ₹10,000; applicant age 21–80; reapply cool-down 30 days and 3-rejection cap; review SLA 48 h; PII retention 90 days after the loan ends; upload limit 5 MB; first instalment due one period after disbursal; biweekly = every 15 days; no late fee. Full Aadhaar storage is a business decision with legal exposure (Aadhaar Act / DPDP) — the design isolates it so switching to last-four-only is a small change.
