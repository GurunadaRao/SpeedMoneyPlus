# Phase 3 — Mapping the report onto the code that exists

*   **Input:** [phase3-report.md](./phase3-report.md) (Phase 3 Final Report v1.0)
*   **Checked against:** `server/src/**`, `customer/lib/**`, `admin/lib/**`, `agent/lib/**`, `docs/loan-server-reference.md`, as of 2026-12-02
*   **Purpose:** The report was written without the current code in view. Before designing, this file records, per
    module, what is already built, what is missing, and where the report contradicts the code. Each contradiction
    needs a decision before the design can be written; they are collected in §3.

--------------------------------------------------------------------------------

## 1. The report assumes a different codebase in five places

These are not module gaps. They change file paths, names, and the runtime for almost every module.

| # | The report says | The code has | Effect if the report is followed literally |
|---|---|---|---|
| G1 | Backend at `backend/src/...` | `server/src/...` (Express 5, one process) | Every file path in the deliverables is wrong. Mechanical: use `server/src`. |
| G2 | Cloud Functions in `functions/` (`onLoanWritten`, `onProfileRequestWritten`, `onAuditCreated`, scheduled scans) | No `functions/` folder. Background work runs inside the server: `server/src/jobs/index.js` runs `markOverdue`, `reviewSlaScan`, `purgeFiles`, `purgePii` on timers and exposes `POST /internal/jobs/:name`. Notifications are written **inside the same Firestore transaction** as the state change (`lib/notify.js`). | Adding Cloud Functions creates a second deployable, a second runtime, and a second place where loan rules live. Triggers on document writes also fire on every retry and need their own idempotency. **Decision D-A.** |
| G3 | Storage is **Cloudinary** (private, signed URLs) | Storage is **Firebase Storage / GCS** behind `server/src/loans/filestore.js` (`signUpload`, `read`, `signedReadUrl`, `remove`; memory store for tests). Uploads already use V4 signed URLs with a size limit enforced by storage. | Switching means a new vendor, new keys, and re-testing the byte-level file inspection. Adding Cloudinary only for generated PDFs means two stores. **Decision D-B.** |
| G4 | Loan states `underReview`, `approved`, `disbursed`, `closed`, `rejected`, `deleted`; collection `loan_applications` | States `UNDER_REVIEW`, `APPROVED`, `ACTIVE`, `CLOSED`, `REJECTED`, `CANCELLED` (`loans/loan.fsm.js`); collection `loans` | Mechanical rename: `disbursed` = `ACTIVE`, `loan_applications` = `loans`. A new `DELETED` state is a real FSM change (see M1). |
| G5 | Shared Flutter package `packages/sm_ui/` | No `packages/`. Three separate apps, each with its own `core/` (theme, widgets, ApiClient). | A shared package is a new build dependency for all three apps. **Decision D-C.** |

Payment names also differ (mechanical, see M10): `payment_attempts` = `payment_orders`, `transactions` = `loan_payments`,
`webhook_events` = the `eventId` dedupe already in `payments.service.js`.

--------------------------------------------------------------------------------

## 2. Module by module

Legend: **Built** = in code with tests · **Partial** = some of it exists · **Missing** = nothing yet.

### M1 — Admin user & loan management — **Missing** (foundations exist)

| Item | Status | Evidence / note |
|---|---|---|
| Erase customer | Missing | No endpoint. Pieces exist: `purgePii` job deletes full KYC/bank data `piiRetentionDays` (90, an assumption) after a loan ends; `purgeFiles` deletes stored files with retry; `audit_events`. |
| Delete loan | Missing | No `DELETED` state in `loan.fsm.js`. Lending lock exists as `customers/:uid/lending-reset` (admin). |
| Suspend / reactivate | Missing | `users.accountStatus` exists (`onboarding`, `pending_kyc`, `active`, `abandoned`). Apply already refuses anything but `pending_kyc`/`active` (`ACCOUNT_NOT_ELIGIBLE`), so suspension already blocks new applications. Other writes (KYC, bank, e-sign, resubmit, profile edit) do **not** check `accountStatus`. |

Stress points:
*   "Delete loan" for a `CLOSED` loan while "financial records are retained" means the delete only hides the loan.
    What a deleted loan looks like to the customer, to agents, to KPIs, and to the receipt verifier is not stated.
*   `RETENTION_MODE=none` ("purge all") deletes ledger records. For a lender this conflicts with RBI/PMLA record
    keeping; the report keeps it as a config flag. Shipping a flag that makes the system non-compliant is a risk
    even if it is off by default.
*   The statutory period is not given. PMLA requires records for 5 years after the business relationship ends; the
    code's `piiRetentionDays: 90` is unrelated (it covers full Aadhaar/PAN only). **Decision D-D.**

### M2 — Agents & assignment — **Partial**

| Item | Status | Evidence / note |
|---|---|---|
| Agent identity | Built | `agents/{agentId}` with `status active|suspended`; `verifyAgentAuth` (role claim + live status + session age). |
| Create agent / set password / change role | Missing | Admin auth has only `login`, `me`, `logout`. Agent accounts are created by hand today. |
| Assignment | Partial | `loans.assignedAgentId` set by `POST /api/admin/loans/:id/assign-agent` (audited `agent_assigned`). One agent per loan is already guaranteed (single field). No history, no revoke reason, no per-customer assignment. |
| Agent scope | Built | `GET /api/agent/portfolio` lists only loans where `assignedAgentId == me` **and** `status == ACTIVE`; other loans answer 404. |
| Cash collection / handover | Built | `POST /api/agent/payments/cash`, `POST /api/agent/handovers`, admin `handovers/:id/confirm`. |
| Admin agent overview / collections / customers | Missing | No endpoints. |

Stress points:
*   The report allows assignment on `approved` loans, but an agent can do nothing with an approved loan: collections
    need `ACTIVE`, and the portfolio hides non-active loans. Either the agent role grows (field KYC visits?) or
    assignment on `approved` is pre-staging only.
*   `agent_assignments` duplicates `loans.assignedAgentId`. Two sources of truth for "who is assigned" must be kept
    in one transaction, or one of them must go. **Decision D-E.**
*   "Assign a customer" (`customerUid?`) has no defined meaning when the customer has no open loan.

### M3 — Server-side documents — **Missing**

| Item | Status | Evidence / note |
|---|---|---|
| KFS (agreement facts) | Partial | `GET /api/loans/:id/kfs` returns the KFS as JSON plus `kfsHash`; e-sign binds the OTP to that hash (`agreement.service.js`). No PDF. |
| Disbursement certificate, receipt, closure certificate | Missing | Payments carry a `receiptNo`; no document. |
| `loan_documents` collection | Exists for **uploads** (KYC files) with purge-on-delete. Generated documents would be a second kind of record. |

Stress points:
*   Puppeteer ships a full Chromium (~170 MB, plus OS libraries on EC2). Rendering inside the API process takes
    memory and CPU from every request on the same box. It needs a queue or a separate worker; the report renders
    inline inside `disbursement/confirm` and payment capture.
*   Rendering inside a Firestore transaction is impossible (side effects, retries). Generation must happen after
    commit, so a document can be missing for a while: the design needs a "pending" state and a retry job.
*   Hashing the PDF and then *embedding the hash in the PDF footer* is circular: embedding changes the bytes, so the
    footer can never show the hash of the file it is in. The footer can show the hash of the **document data**
    (canonical JSON), not of the PDF. The design must fix this.

### M4 — Receipt security — **Missing**

Nothing exists. Stress points:
*   A public verify endpoint keyed by `receiptId` is enumerable if ids are guessable (`SM-{loanId}-{seq}` is). Use an
    unguessable verification id in the QR, separate from the printed serial.
*   HMAC with a server secret proves nothing to an outside party who cannot check it; it only lets *our* verifier
    detect a forged record. The QR + server lookup is the real anti-forgery control. A public-key signature would
    let third parties verify offline. **Decision D-F** (HMAC as in the report, or an Ed25519 signature).
*   The verification page needs a web host. There is no web app today; Express would serve it.

### M5 — Encryption — **Mostly built**

| Item | Status | Evidence / note |
|---|---|---|
| AES-256-GCM field encryption | Built, stronger than the report | `security/pii.js`: envelope encryption (fresh data key per value, wrapped by a versioned master key), context bound as AAD (a ciphertext moved to another record fails), token `pii1:<ver>:<wrappedKey>:<ct>`. |
| Aadhaar, PAN | Built | `kyc.service.js`, `review.service.js` (resubmit). |
| Bank account | Built | `schemas.js` bank token. |
| Nominee phone | **Missing** | Stored in plain text on the loan. |
| Referral phone | **Missing** | `referrals/{id}.phone` plain text. Used in equality checks (`r.phone === applicantPhone || r.phone === nomineePhone`), so encrypting it needs a keyed hash (blind index) for comparison. |
| Key rotation | Built | Versioned keys + `server/scripts/rotate-pii.js`. Runbook text: missing. |
| Secrets in Secret Manager | Missing | All secrets come from env (`PII_KEYS`, `PII_ACTIVE_KEY`, Razorpay, MSG91, auth proof secret); production guards refuse to start without them. EC2 has no native GCP Secret Manager access; it needs a service-account key, which is itself a secret stored on the box. **Decision D-G.** |

The report's `{ciphertext, iv, authTag, keyVersion}` shape and `crypto.service.js` would replace a stronger
existing scheme with a weaker one (single key, no AAD). The design should keep `pii.js` and extend it.

### M6 — Admin entity navigation — **Partial**

| Item | Status |
|---|---|
| Loans queue + loan detail (terms, checklist, documents, schedule, payments, actions, audited PII view, applicant profile) | Built (`admin/lib/features/loans`) |
| Products and charges | Built (`admin/lib/features/catalog`) |
| Customers list / customer detail / customer's loans | Missing (server and app) |
| Agents list / detail / customers | Missing |
| Collections view | Missing (handover confirm exists server-side only) |
| Loan detail tabs (Overview · Documents · Returns · Payments · Audit) | Partial: one scrolling page today; no audit-trail endpoint per loan |

### M7 — KPIs — **Missing** (one overview endpoint)

`GET /api/admin/overview` (`overview.service.js`) returns current counts. No series, rollups, charts or CSV.
Stress points: "Collection efficiency", "Time-to-disbursement" and "NPA proxy" need exact formulas (what counts as
due, which timestamps); the report only names them. Firestore cannot group by day across collections on the
server, so rollups are needed from the start, and the rollup job must be idempotent per day.

### M8 — Drawer navigation — **Partial**

| App | Today |
|---|---|
| Customer | `CustomerPortalShell`: drawer on narrow screens, sidebar at ≥ 900 px (already the "rail on wide screens" pattern). Items: Dashboard, Loans, Repayments, Products, Profile. Missing: Notifications, Settings. |
| Admin | Tabbed console frame (`admin/lib/features/console`). No drawer/rail. |
| Agent | **Only a splash screen.** The agent app is not built. |

The report treats the agent app as needing only a drawer. In fact the agent features in Sprints 2–3 (portfolio,
cash collection, handover, UPI QR, agent notifications) have no app to live in. This is the largest unplanned gap.

### M9 — Notifications — **Partial (in-app only)**

| Item | Status |
|---|---|
| In-app inbox, customer | Built: `users/{uid}/notifications` written in the same transaction as the event, PII-free text, TTL `notificationRetentionDays`. |
| In-app inbox, admin | Built: one shared `admin_inbox` collection (not per-admin), `GET/POST /api/admin/notifications[/read]`. |
| Matrix events | Customer: returned, approved, rejected, bank verified, disbursed, overdue, payment received/reversed, closed. Admin: submitted, KYC submitted, bank submitted, e-sign, resubmitted, SLA, payment needs review, file purge failed. Missing: customer "application submitted", "disbursement started", "EMI due soon", "account suspended", "edit request decided"; admin "disbursed", "overdue", "collection", "closed"; **all agent events**. |
| FCM push | **Missing everywhere**: no `firebase_messaging` in any app, no token storage, no sender. |
| Customer inbox UI / API | Missing: no customer endpoint to list/read notifications, no screen. |

Stress points: "idempotent, keyed by event" is already true by construction (written in the business
transaction), so Cloud Function triggers would *reduce* reliability. Push must be sent **after** commit (a retried
transaction must not push twice): an outbox (`push_outbox`) drained by a job is the usual shape.

### M10 — Razorpay — **Mostly built**

| Item | Status | Evidence |
|---|---|---|
| Server-authoritative order | Built | `POST /api/loans/:id/payments/order` → `payment_orders`; amount decided by the server. |
| Webhook HMAC over raw body | Built | `payments.webhook.js` + `gateway.js` (`timingSafeEqual`), raw-body route mounted before JSON parsing, rate-limited. |
| Idempotent capture → ledger allocation oldest-first | Built | `payments.service.js` (`eventId` dedupe, `finance/allocation.js`); unmatched payments go to the admin inbox (`payment_needs_review`). |
| Reversal | Built | `POST /api/admin/payments/:id/reverse` (customer notified). |
| Agent cash | Built | `/api/agent/payments/cash`, handovers. |
| Replay window on webhook | Missing (dedupe by event id exists; no timestamp window). |
| Client-side checkout | **Missing**: customer app has a `PaymentCheckout` interface with an "unavailable" stub; `razorpay_flutter` not added. |
| `verify-payment` client fallback | Missing (by design: the webhook is the only source of truth today). |
| Daily reconciliation vs Razorpay settlements | Missing. |
| Agent UPI QR | Missing (and there is no agent app, see M8). |
| Receipt per payment (M3/M4) | Missing. |

The report's new tables (`payment_attempts`, `transactions`, `webhook_events`) are renames of what exists; only
`receipts` is new.

--------------------------------------------------------------------------------

## 3. Decisions needed before the design is written

The report marks all decisions as locked, but these questions come from conflicts with the code, which the report
did not see. Each will be put to the author one at a time during drafting.

| Id | Question | Why it cannot be defaulted |
|---|---|---|
| D-A | Background work and triggers: Cloud Functions (report) or the existing in-server jobs + transactional outbox? | Changes deployables, runtime and every notification path. |
| D-B | Document storage: Cloudinary (report) or the existing Firebase Storage `filestore`? | New vendor vs existing tested path. |
| D-C | Shared UI: new `packages/sm_ui` (report) or per-app shells? | Adds a cross-app dependency. |
| D-D | Statutory retention period, and what `RETENTION_MODE=none` is allowed to delete. | Legal, not technical. |
| D-E | Assignment record: `agent_assignments` only, `loans.assignedAgentId` only, or both? | Two sources of truth. |
| D-F | Receipt integrity: HMAC (report) or public-key signature? | Decides whether anyone but us can verify. |
| D-G | Secrets: GCP Secret Manager from EC2 (report), AWS Secrets Manager (native to EC2), or env files (today)? | Hosting fact the report does not address. |
| D-H | Scope of the agent app: build it in Phase 3 (needed for M2, M9 agent events, M10.5 UPI QR) or drop agent-facing items from Phase 3? | Largest unplanned piece of work. |
| D-I | Puppeteer placement: in the API process, or a separate worker? | Memory/CPU on one EC2 box. |

## 4. What is already safe to reuse

`security/pii.js` (encryption + rotation), `loans/filestore.js` (storage), `loans/gateway.js` + `payments.webhook.js`
+ `payments.service.js` (payments), `lib/notify.js` (in-app inbox), `lib/audit.js`, `lib/idempotency.js`,
`lib/fsm.js` + `lib/versioned.js` (state + optimistic locking), `security/permissions.js` (role → permission),
`jobs/index.js` (scheduler + `/internal/jobs`), the customer `CustomerPortalShell`, the admin loan console and catalog.
