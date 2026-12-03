# SpeedMoney — Phase 3: Admin Operations, Documents, Notifications & Payments — Final Report

> Source: pasted by the product owner on 2026-12-02. Kept verbatim as the input to the Phase 3 design
> (`docs/phase3/module-mapping.md` maps it onto the code that exists today).

**Version:** 1.0 (Final — all decisions locked)
**Date:** 2026-12-02
**Scope:** Admin user/loan management · Agent management & assignment · Server-side document generation (Puppeteer) · Receipt security & anti-forgery · Encryption · Entity-wise admin navigation · Data visualisation · Drawer navigation · Notification system (FCM) · Razorpay payment mapping
**Prerequisite:** Phase 1 (Onboarding) + Phase 2 (Loan Lifecycle) complete.
**Stack:** Flutter (UI only) · Node.js/Express (all logic) · Firebase (Auth + Firestore + FCM) · Cloudinary (private storage) · Puppeteer (PDF) · Razorpay (payments) · Google Secret Manager (keys).

---

## Locked decisions (final)

| # | Decision | Locked value |
|---|---|---|
| 1 | Retention | **`RETENTION_MODE = "statutory"`** — PII erased on request; financial records retained per law (PMLA/RBI), then purged. Config flag `none` available but not default. |
| 2 | Field-level encryption | **Yes** — AES-256-GCM on Aadhaar, PAN, bank account, nominee phone, referral phone. Keys in Secret Manager. |
| 3 | PDF engine | **Puppeteer** (HTML→PDF, branded templates) |
| 4 | Verification domain | **`speedmoneyplus.in`** (EC2, dev). Build now; **feature-flagged** via `VERIFY_BASE_URL` + `// TODO(prod)` comments. |
| 5 | Assignment trigger | **Admin manual** (any time; `disbursed` or `approved` loans) |
| 6 | SMS fallback | **No** — FCM + in-app inbox only |
| 7 | KPIs | The 8 listed (M7) |
| 8 | Admin re-auth | **No** — typed confirmation + reason + audit retained |
| 9 | Nominee/referral | From Phase 2 v1.1 (locked) |
| 10 | Backend-only writes | All mutations via `/api/*`; Flutter read + API only |

---

## Module map

| # | Module | Priority |
|---|---|---|
| M1 | Admin User & Loan Management | P0 |
| M2 | Agent Management & Assignment | P0 |
| M3 | Server-Side Document Generation | P0 |
| M4 | Receipt Security & Anti-Forgery | P0 |
| M5 | Encryption (field-level + secrets) | P0 |
| M6 | Admin Entity-Wise Navigation | P1 |
| M7 | Data Visualisation (KPIs) | P1 |
| M8 | Drawer-Based Navigation | P1 |
| M9 | Notification System (FCM matrix) | P0 |
| M10 | Razorpay Payment Integration & Mapping | P0 |

---

# M1 — Admin User & Loan Management

## Scope
Admin can erase a customer, delete a loan, suspend/reactivate an account. All audited. `RETENTION_MODE` governs erasure behaviour.

## M1.1 Erase customer
`POST /api/admin/users/:uid/erase { reason }`

**Guards:**
- No open loan (`underReview`/`approved`/`disbursed`) → else `409 OPEN_LOAN_EXISTS`.
- Typed confirmation "DELETE" (client) + reason required.
- Admin role claim check. No re-auth (decision #8).

**Actions (transaction where possible):**
- `users/{uid}`: PII fields (name, phone, email, address, DOB) → tombstones; `accountStatus: "erased"`.
- Delete `device_bindings/*`, FCM tokens, `private/kyc`, `nominee`/`referral` phone (encrypted → deleted).
- Cloudinary assets → delete (retry queue).
- **`RETENTION_MODE=statutory`:** retain `loan_applications` financial fields, `transactions`, `receipts`, `audit_events` (PII-scrubbed); purge after statutory period via scheduled job.
- **`RETENTION_MODE=none`:** purge all.
- Audit: `user_erased { reason, mode }`.

## M1.2 Delete loan
`DELETE /api/admin/loans/:loanId { reason }`

- **Allowed only:** `rejected` or `closed` → else `409 LOAN_NOT_TERMINAL`.
- Soft-delete: `deletedAt`, `deletedBy`, `status: "deleted"` (tombstone); release `loan_locks`.
- Cloudinary assets deleted; financial docs retained per `RETENTION_MODE`.
- Typed confirmation + reason. Audit: `loan_deleted`.

## M1.3 Suspend / reactivate
`POST /api/admin/users/:uid/access { action: "suspend"|"reactivate", reason }`

- Sets `accountStatus: "suspended"` / restores `active` (or `pending_kyc`).
- Suspended: can read own data + pay existing EMIs; **cannot** create/mutate applications or edit requests.
- Audit: `account_suspended` / `account_reactivated`.

## Deliverables
`adminUser.service.js`, `adminLoan.service.js`, retention config, tests (open-loan block, PII scrub, mode behaviour, suspension write-block).

---

# M2 — Agent Management & Assignment

## M2.1 Create agent
- `POST /api/admin/staff { name, phone, email, role: "agent" }` → Firebase user + `role: "agent"` claim + `users/{uid}` staff profile + `agent_profiles/{uid}`.
- `POST /api/admin/staff/:uid/role`, `POST /api/admin/agents/:uid/password`.

## M2.2 Assignment
New collection `agent_assignments/{assignmentId}`:
```jsonc
{ assignmentId, agentUid, customerUid, loanId, assignedBy, assignedAt,
  status: "active"|"revoked", revokedAt, revokedBy, reason }
```
- `POST /api/admin/agents/:uid/assign { customerUid?, loanId? }` — **manual, admin-triggered** (decision #5). Allowed for `disbursed` or `approved` loans.
- `POST /api/admin/agents/:uid/assignments/:id/revoke { reason }`.
- `GET /api/admin/agents/:uid/assignments`.
- **One active assignment per loan**; reassign = revoke + create.
- Agent read scope: only active assignments.

## M2.3 Agent overview (admin)
- `GET /api/admin/agents/:uid/overview` → profile, active assignments, today's collections, cash-in-hand, overdue count.
- `GET /api/admin/agents/:uid/collections` (date/loan filters).
- `GET /api/admin/agents/:uid/customers` → assigned customers.

## Deliverables
`agent.service.js`, `assignment.service.js`, `agent_assignments` rules, admin UI (list/detail/assign), tests (single-active, scope, revocation).

---

# M3 — Server-Side Document Generation

## M3.1 Engine
- **Puppeteer** renders versioned HTML templates with Handlebars.
- Templates: `backend/src/documents/templates/{type}/{version}.html`.
- Header: logo, company name, title, loan ID, date, page numbers. Footer: disclaimer + hash.

## M3.2 Document types
| Document | Trigger | Key data |
|---|---|---|
| E-sign agreement | `esign/verify-and-sign` | terms, KFS, schedule, nominee, referral, signatures, hash |
| Disbursement certificate | `disbursement/confirm` | amount, UTR, bank, date, proof |
| EMI receipt | each captured payment | amount, instalments, txn ID, UTR, date |
| Loan closure certificate | `loan_closed` | final settlement, closure date |

## M3.3 Pipeline (inject → store → retrieve)
1. **Inject:** fetch loan data → render template → Puppeteer PDF buffer.
2. **Hash:** SHA-256 of PDF → embed in footer + store.
3. **Store:** Cloudinary **private** signed upload → `documents/{docId}`:
   ```jsonc
   { docId, type, loanId, uid, cloudinaryPublicId, secureUrl, sha256Hash,
     templateVersion, generatedAt, generatedBy, status: "active"|"revoked" }
   ```
4. **Retrieve:** `GET /api/documents/:docId/download` → short-lived signed URL (never raw URL).
5. **Delete:** Cloudinary delete + retry queue.

## M3.4 Verification URL
QR encodes `https://speedmoneyplus.in/verify/r/{receiptId}` via:
```js
const VERIFY_BASE_URL = process.env.VERIFY_BASE_URL || "https://speedmoneyplus.in";
// TODO(prod): switch to production verification domain
```
Build against EC2 now; feature-flagged for prod.

## Deliverables
`document.service.js`, templates, `documents` collection + rules, signed-download endpoint, tests (render, hash stability, URL expiry, delete retry).

---

# M4 — Receipt Security & Anti-Forgery

## M4.1 Visual security
- **Dynamic watermark:** diagonal semi-transparent `loanId + receiptId + timestamp` + logo on every page.
- **QR:** `VERIFY_BASE_URL/r/{receiptId}` → verification page (valid/revoked + hash; **no PII**).
- **Serial:** `SM-{loanId}-{seq}`.

## M4.2 Cryptographic integrity
- **SHA-256** of PDF stored in `documents.sha256Hash` + embedded footer.
- **HMAC-SHA256** of hash with `DOC_SIGNING_SECRET` (Secret Manager) → `signature` in `documents` + PDF metadata.
- **Verify endpoint:** `GET /api/verify/receipt/:receiptId` → `{ valid, sha256Hash, signature, status, generatedAt }`; recomputes + compares. Rate-limited (no enumeration).

## M4.3 Revocation
- Reversal → receipt `revoked`; verification page shows "REVOKED"; re-download overlays revocation.
- Immutable: never regenerate with different data; corrections = new receipt + revoke old.
- Audit every generation/verification/revocation.

## Deliverables
Watermark/QR/serial in template, HMAC + verify endpoint, revocation flow, public verification page (mobile-responsive), tests (tamper detection, revocation, enumeration resistance).

---

# M5 — Encryption (field-level + secrets)

## M5.1 Layers
- **In transit:** TLS 1.2+ (automatic). ✅
- **At rest:** Firestore/Cloudinary/GCS managed encryption (automatic). ✅
- **Field-level (built here):** sensitive fields encrypted before Firestore write.

## M5.2 Encrypted fields (locked)
| Field | Location |
|---|---|
| Full Aadhaar | `private/kyc` |
| Full PAN | `private/kyc` |
| Bank account number | `loan.bank` |
| Nominee phone | `loan.nominee` |
| Referral phone | `referrals` |

Not encrypted: masked Aadhaar/PAN, amounts, names/DOB/address (needed for display/search).

## M5.3 Mechanism
- **AES-256-GCM**; key from **Google Secret Manager** (`FIELD_ENCRYPTION_KEY`).
- Stored shape: `{ ciphertext, iv, authTag, keyVersion }`.
- `crypto.service.js`: `encrypt(plaintext)` / `decrypt(record)`; decrypt only on authorized reads (admin KYC view, document generation).
- **Key rotation:** `keyVersion` per record; background re-encrypt job; runbook.

## M5.4 Secrets
All secrets in Secret Manager (not env): `AUTH_PROOF_SECRET`, `DOC_SIGNING_SECRET`, `FIELD_ENCRYPTION_KEY`, Razorpay keys, Cloudinary keys, MSG91 keys. Loaded at startup; redacted from logs.

## Deliverables
`crypto.service.js`, Secret Manager integration, encrypted fields on the 5 targets, rotation runbook, tests (round-trip, rotation, tamper detection).

---

# M6 — Admin Entity-Wise Navigation

## Hierarchy
```
Agents list → Agent detail (status, collections, assignments)
  → Assigned customers → Customer detail (default data)
    → Customer's loans → Loan detail (full application, tabs)
```
Separate top-level: Customers, Loans, Agents, Collections, Products, Analytics, Settings.

## Endpoints
- `GET /api/admin/agents`, `/agents/:uid`, `/agents/:uid/customers`
- `GET /api/admin/customers/:uid`, `/customers/:uid/loans`
- `GET /api/admin/loans/:loanId` (full detail)
- Pagination (default 20), search, filters per entity.

## UI
Each entity = own screen with header, breadcrumb, tabs (Loan detail: Overview · Documents · Returns · Payments · Audit). No mixed data. Soft-deleted entities shown with a "deleted" badge.

## Deliverables
Routes per entity, Flutter screens with breadcrumbs + tabs, pagination/search/filter components, drill-down tests.

---

# M7 — Data Visualisation (KPIs)

## KPI set (locked — 8)
| KPI | Chart |
|---|---|
| Applications/day | line |
| Approval rate | gauge |
| Disbursement volume | bar |
| Collection efficiency | line |
| Overdue ratio | bar |
| Agent productivity | bar |
| Time-to-disbursement | histogram |
| NPA proxy (overdue > 90d / outstanding) | line |

## Endpoints
- `GET /api/admin/analytics/kpis?range=7d|30d|90d`
- `GET /api/admin/analytics/series?metric=...&range=...`
- Aggregations from Firestore; **hourly/daily rollups** into `analytics_rollups/{date}` for performance; real-time only for today's counters.

## UI
- Flutter `fl_chart` (or equivalent); mobile-responsive (cards stack, charts resize); date-range picker; CSV export.

## Deliverables
Analytics service + rollup jobs, KPI endpoints, Flutter dashboard, responsive layouts, tests (aggregation, rollup idempotency).

---

# M8 — Drawer-Based Navigation (all 3 apps)

## Design
- **Customer:** Home, Products, My Loans, EMIs, Profile, Notifications, Settings.
- **Admin:** Dashboard, Customers, Loans, Agents, Collections, Products, Analytics, Settings.
- **Agent:** Portfolio, Collections, Handovers, Profile, Settings.
- Shared `AppDrawer` in `packages/sm_ui/`; role-aware; responsive (drawer on mobile, **NavigationRail** on tablet/desktop for admin).

## Deliverables
`sm_ui` drawer package, per-app configs, navigation tests (deep links, back stack).

---

# M9 — Notification System (FCM matrix)

## Matrix (locked)
| Event | Customer | Admin | Agent | Trigger |
|---|---|---|---|---|
| Application submitted | ✅ | ✅ | — | `onLoanWritten` |
| Field returned | ✅ | — | — | return-fields |
| KYC approved | ✅ | — | — | verify-kyc |
| Loan rejected | ✅ | — | — | reject |
| Bank verified | ✅ | — | — | verify-bank |
| E-sign completed | ✅ | ✅ | — | esign |
| Disbursement started | ✅ | — | — | disbursement/start |
| Disbursed | ✅ | ✅ | ✅ (if assigned) | disbursement/confirm |
| EMI due soon | ✅ | — | ✅ (assigned) | `emiOverdueScan` |
| EMI overdue | ✅ | ✅ | ✅ | `emiOverdueScan` |
| Payment success | ✅ | — | ✅ | payment capture |
| Collection recorded | ✅ | ✅ | ✅ | collections |
| Loan closed | ✅ | ✅ | ✅ | ledger |
| Edit request submitted | — | ✅ | — | `onProfileRequestWritten` |
| Edit request decided | ✅ | — | — | admin action |
| SLA breach | — | ✅ | — | `reviewSlaScan` |
| Account suspended | ✅ | — | — | admin action |
| New assignment | — | — | ✅ | assignment create |

## Rules
- **PII-free push** (generic title/body + deep link); full text in in-app inbox.
- **Idempotent:** `users/{uid}/notifications/{nid}`, `admins/{uid}/inbox/{eventId}` keyed by event.
- **Tokens:** `users/{uid}/fcm_tokens/{token}`; delete on logout + `deleteToken()`.
- **No SMS fallback** (locked #6); in-app inbox covers stale tokens.
- Foreground banners + deep links in all apps.
- Consolidate customer notifications into `functions/`.

## Deliverables
Matrix doc, Cloud Function triggers (`onLoanWritten`, `onProfileRequestWritten`, `onAuditCreated`, `emiOverdueScan`, `reviewSlaScan`, payment/collection triggers), per-app inbox + push handling, token lifecycle, tests (idempotency, PII-free, token deletion).

---

# M10 — Razorpay Payment Integration & Mapping

## M10.1 Order creation
`POST /api/payments/create-order { loanId, instalments? }`
- Validate ownership + `disbursed`.
- Server-authoritative `payableAmount` (oldest-first preview).
- Razorpay order: `receipt = loanId`, `notes = { uid, loanId, instalmentIds }`.
- Store `payment_attempts/{attemptId}` (`orderId`, `uid`, `loanId`, `amount`, `status: created`).
- Return `orderId`, `qrId`, `upiIntentUrl`.

## M10.2 Webhook & verification
- `POST /api/payments/webhook` — HMAC-SHA256 verified, replay window.
- On `payment.captured`: idempotent (`webhook_events/{eventId}`) → map via `orderId` → record `transactions/{txnId}` → allocate ledger oldest-first → generate receipt (M3/M4) → notify.
- `POST /api/payments/verify-payment` (client fallback) — same allocation, idempotent.

## M10.3 Mapping tables
```jsonc
// transactions/{txnId}
{ txnId, uid, loanId, orderId, razorpayPaymentId, amount, instalmentIds,
  allocatedAt, receiptId }

// receipts/{receiptId}
{ receiptId, txnId, docId, sha256Hash, status }
```

## M10.4 Reconciliation & reversals
- **Daily** settlement reconciliation vs Razorpay; mismatches → admin inbox.
- `POST /api/collections/reversals` → reverse ledger + revoke receipt (M4).

## M10.5 Agent UPI QR
`POST /api/collections/upi/qr` → dynamic Razorpay QR tied to loan + agent; status poll; confirm.

## Deliverables
Payment service (order/webhook/verify/reconcile), mapping tables, receipt hook, reconciliation job, tests (webhook idempotency, mapping, reconciliation, reversal).

---

## Action plan (sequenced)

| Sprint | Modules | Focus |
|---|---|---|
| **1 — Foundations** | M5, M1, M9 | Encryption + Secret Manager; erase/delete/suspend; notification matrix + triggers |
| **2 — Documents & Agents** | M3, M4, M2 | Puppeteer pipeline; receipt security + verify (`speedmoneyplus.in`, flagged); agent assignment |
| **3 — Payments** | M10 | Razorpay order → webhook → mapping → receipts → reconciliation |
| **4 — Admin UX** | M6, M8, M7 | Entity drill-down; shared drawer; KPIs + charts |
| **5 — Hardening** | All | Erasure/retention tests, encryption rotation drill, idempotency (webhooks/notifications), reconciliation edge cases |

---

## Guarantees (Phase 3)

- **Admin control:** erase (PII scrub, `statutory` retention), delete terminal loans, suspend/reactivate — typed confirm + reason + audit, no re-auth.
- **Agents:** manual assignment only; one active per loan; admin overview (status/collections/customers) with drill-down.
- **Documents:** Puppeteer templates, branded, hashed, Cloudinary private, signed download.
- **Receipts:** watermark + QR + serial + HMAC; public verification at `speedmoneyplus.in` (feature-flagged); revocation; immutable.
- **Encryption:** AES-256-GCM on Aadhaar, PAN, bank account, nominee/referral phone; Secret Manager; rotation runbook.
- **Navigation:** entity-wise separation; shared drawer; responsive (rail on tablet/desktop).
- **KPIs:** 8 metrics, rollups, responsive charts, CSV export.
- **Notifications:** FCM-only matrix, PII-free, idempotent, token lifecycle.
- **Payments:** server-authoritative, webhook idempotent, fully mapped (`payment_attempts` → `transactions` → `receipts`), daily reconciliation, reversible.

---

**End of Phase 3 Report v1.0.**
