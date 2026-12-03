# SpeedMoney — Loan Lifecycle: End-to-End User Stories (Detailed)

> **Status (2026-12-02):** These stories state **product intent**. The server is already built, and its contract is [loan-server-reference.md](loan-server-reference.md): endpoint paths, status names, field names and money units (paise, basis points) come from there. Where the two disagree, see [Gaps against the built server](#gaps-against-the-built-server) at the end of this file.

**Format:** Given / When / Then acceptance criteria per story, with actor, entry state, exit state, endpoints, and failure stories. Stories are grouped by actor and ordered chronologically.

---

## Story Map (index)

| # | Actor | Story | Entry → Exit |
|---|---|---|---|
| A1 | Admin | Author a loan product | — → product live |
| A2 | Admin | Edit / deactivate a product | live → updated/inactive |
| C1 | Customer | Browse products | — → product selected |
| C2 | Customer | Configure loan (amount/tenure) | selected → configured |
| C3 | Customer | Enter income, employment, nominee | configured → filled |
| C4 | Customer | Add referral (OTP) | — → referral verified |
| C5 | Customer | Submit application | filled → `underReview` + lock |
| C6 | Customer | Submit biodata | `underReview` → biodata saved |
| C7 | Customer | Upload KYC docs + selfie | → docs saved |
| A3 | Admin | Review application (return/reject/approve) | `underReview` → `underReview`/`rejected`/`approved` |
| C8 | Customer | Fix returned fields | `underReview` → resubmitted |
| C9 | Customer | Submit bank details | `approved` → bank pending |
| A4 | Admin | Return / verify bank | `approved` → bank verified |
| C10 | Customer | Review KFS + e-sign | `approved` → e-signed |
| A5 | Admin | Start disbursement | `approved` → payout started |
| A6 | Admin | Confirm disbursement | → `disbursed` |
| C11 | Customer | Pay EMI online (Razorpay) | `disbursed` → paid |
| G1 | Agent | Collect in field | `disbursed` → paid |
| A7 | Admin | Manage handovers / reversals | — → reconciled |
| S1 | System | Overdue scan | — → notifications |
| S2 | System | Review SLA scan | — → admin inbox |
| S3 | System | Close loan | `disbursed` → `closed` + lock released |

---

## A1 — Admin authors a loan product

**As an Admin**, I want to create a loan product with amount range, tenure tiers, and per-tenure flat interest rates, so that customers can see and apply for it.

**Given** I am an authenticated admin
**When** I submit `POST /api/admin/loan-products` with:
- `title`, `description`, `logoUrl`
- `minAmount`, `maxAmount`, `amountInterval`, `allowedAmounts`
- `tenureTiers: [{tenureMonths, interestRate}, …]`
- `allowBiweekly`, `assetDocumentThreshold`
**Then** the backend validates:
- `minAmount ≤ maxAmount`; `amountInterval > 0`
- every `allowedAmounts` ∈ `[min,max]` and a multiple of `amountInterval`
- `tenureTiers` non-empty, ascending, no duplicate tenure, every `interestRate > 0`
- `assetDocumentThreshold ≤ maxAmount`
**And** creates `loan_products/{productId}` with `status: active`, `isLive`, `createdBy`, `schemaVersion`.
**And** appends `audit_events` (`loan_product_created`).

**Failure stories:**
- Invalid tiers → `422 INVALID_TENURE_TIERS`
- Amounts out of range → `422 INVALID_AMOUNT_RANGE`
- Non-admin → `403`

**Exit:** product visible in customer catalog when `isLive`.

---

## A2 — Admin edits / deactivates a product

**As an Admin**, I want to edit or deactivate a product without changing in-flight loans.

**Given** a product exists and loans are in flight
**When** I `PATCH /api/admin/loan-products/:id` (e.g., change rates or set `isLive: false`)
**Then** the product doc updates; **in-flight loans are unaffected** because each loan snapshotted its product terms at apply (`loan.productSnapshot`).
**And** `audit_events` records the diff.

**Failure:** editing to invalid config → `422`; non-admin → `403`.

---

## C1 — Customer browses products

**As a Customer**, I want to see live products, so I can choose one.

**Given** I am an onboarded, `active` customer
**When** the app calls `GET /api/loans/products`
**Then** it returns only `status: active && isLive: true` products, sorted by title.
**And** cards show title, "Up to ₹max", logo/fallback.
**And** the home carousel shows featured products; the catalog grid shows all.

---

## C2 — Customer configures loan amount and tenure

**As a Customer**, I want to pick amount, tenure tier, and frequency, and see the estimated repayment, so I understand the cost before applying.

**Given** I selected a product
**When** I choose an amount (slider snapped to `amountInterval`, or an `allowedAmounts` chip), a **tenure tier**, and frequency (biweekly if `allowBiweekly`, else monthly)
**Then** the app shows a live estimate: **EMI, total interest, total payable, instalment count, APR** (server-computed).
**And** amount is bounded `[minAmount, maxAmount]`; tenure is exactly one tier.

**Failure:** amount out of range → UI blocks; tampered request → `422`.

---

## C3 — Customer enters income, employment, and nominee

**As a Customer**, I want to enter my income/employment and nominee details, so my application is complete.

**Given** I configured the loan
**When** I submit:
- employment type ∈ `salaried | self_employed | micro_enterprise | agriculture`
- monthly net income ≥ `app_config/lending.minMonthlyIncome`
- employer/business/farm name (≥2 chars) and address (≥5 chars)
- **nominee:** name (≥3), phone (10-digit), **relationship (required enum)**
**Then** the app validates client-side (UX) and the backend re-validates on submit.

**Rules enforced at submit:** nominee phone ≠ applicant phone; nominee phone ≠ referral phone; relationship present.

**Failure:** income below min → `422 INCOME_BELOW_MIN`; missing relationship → `422 NOMINEE_RELATIONSHIP_REQUIRED`; phone collision → `422 INVALID_NOMINEE_PHONE`.

---

## C4 — Customer adds a referral (OTP-verified)

**As a Customer**, I want to add a referral number and verify it by OTP, so the referrer's consent is captured.

**Given** I entered an optional referral phone on the apply screen
**When** I call `POST /api/referrals/start`
**Then** the backend validates the phone (≠ applicant, ≠ nominee; valid Indian mobile), sends an OTP to the referral number via MSG91, creates `referrals/{refId}` (`status: pending`, `referredLoanId: null`) and an `auth_proofs` entry (TTL 10 min), and returns `referralId`.

**When** I enter the OTP the referrer shared and call `POST /api/referrals/verify { referralId, otp }`
**Then** the backend consumes the proof, sets `referrals/{id}.status = verified`, and returns the verified `referralId` (still unattached to a loan).

**Failure stories:**
- OTP wrong → `401 REFERRAL_OTP_INVALID`
- OTP expired → `410 REFERRAL_OTP_EXPIRED`; I can restart (resendCount++, **max 3**)
- Phone collision → `422 INVALID_REFERRAL_PHONE`
- Skipping referral → allowed; loan proceeds with `referral: null`.

---

## C5 — Customer submits the application (atomic)

**As a Customer**, I want to submit my application, so it enters underwriting.

**Given** Step 2 is complete (income, employment, nominee; referral verified if provided)
**When** I call `POST /api/loans/applications` with an `Idempotency-Key` and `{ productId, amount, tenureMonths, frequency, employment, income, nominee, referralId? }`
**Then** the backend:
1. validates product live, amount in range, tenure matches a tier, income ≥ min, nominee valid, referral `verified` (if present)
2. checks `loan_locks/{uid}` absent (create-if-absent)
3. in **one transaction**: creates `loan_applications/{loanId}` (`underReview`, `version:1`, `biodataSubmittedAt`, `productSnapshot`, `nominee`, `referral`), creates `loan_locks/{uid}`, links `referrals/{refId}.referredLoanId`/`referredUid`, appends `audit_events` + `device_events`
4. returns `{ loanId }`

**Failure stories:**
- Active loan exists → `409 ACTIVE_LOAN_EXISTS`
- Product not live → `422 PRODUCT_NOT_LIVE`
- Amount/tenure invalid → `422`
- Referral not verified → `422 REFERRAL_NOT_VERIFIED`
- Duplicate retry with same Idempotency-Key → returns the original `loanId` (no double-create)

**Exit:** `underReview`; lock held.

---

## C6 — Customer submits biodata

> **Dropped (D2).** Biodata comes from the onboarding profile, and the age rule is checked at apply. Kept below for the record.

**As a Customer**, I want to submit my biodata, so underwriting can begin.

**Given** my loan is `underReview`
**When** I call `PATCH /api/loans/:loanId/biodata` with applicantName (≥3), DOB (age 21–80), gender, email, employment, income, employer, address, city, state, pincode (6 digits)
**Then** the backend validates and writes the fields, sets `biodataSubmittedAt`, appends audit.
**And** the loan remains `underReview`.

**Failure:** invalid pincode → `422`; locked loan (`documentsVerifiedAt` set) → `423 LOAN_LOCKED`.

---

## C7 — Customer uploads KYC documents and selfie

**As a Customer**, I want to upload Aadhaar, PAN, selfie, signature (and asset doc if high value), so the admin can verify me.

**Given** biodata is submitted
**When** I upload each document via the backend (signed Cloudinary upload), entering Aadhaar (12 digits) and PAN (`^[A-Z]{5}[0-9]{4}[A-Z]{1}$`)
**Then** the backend stores full Aadhaar/PAN in `loan_applications/{loanId}/private/kyc`, writes masked copies to the parent loan, and sets `documentsSubmittedAt`.
**And** an asset document is **mandatory** when `requestedAmount ≥ product.assetDocumentThreshold`.
**And** the selfie is front-camera-only with face detection (client capability).

**Failure:** invalid Aadhaar/PAN format → `422`; missing mandatory asset doc → `422 ASSET_DOC_REQUIRED`; oversized file → `413`.

---

## A3 — Admin reviews the application (return / reject / approve)

**As an Admin**, I want to return specific fields, reject, or approve, so only valid applications proceed.

### A3a — Return
**Given** the loan is `underReview`
**When** I call `POST /api/admin/loans/:loanId/return-fields { fields, reason, note }`
**Then** the backend sets `fieldStates[field] = {status:'returned', reason, note, by, at}`, increments `version`, sets `hasActiveReturns`/`activeReturnedFieldIds`, appends audit, and queues Cloudinary deletion of the returned asset.
**And** the customer sees a return banner.

### A3b — Reject
**Given** the loan is `underReview`
**When** I call `POST /api/admin/loans/:loanId/reject { adminRemarks }` (remarks **required**)
**Then** status → `rejected`, `loan_locks/{uid}` is released, audit appended, customer notified.
**And** the customer may reapply after the cooldown (30 days, max 3 attempts).

### A3c — Approve
**Given** documents are valid
**When** I call `POST /api/admin/loans/:loanId/verify-kyc`
**Then** the backend sets `documentsVerifiedBy/At` (immutable), status → `approved`, audit appended, customer notified.
**And** Stage 5 (bank) unlocks.

**Failure:** out-of-order (no `documentsSubmittedAt`) → `409`; non-admin → `403`; reject without remarks → `422 ADMIN_REMARKS_REQUIRED`.

---

## C8 — Customer fixes returned fields

**As a Customer**, I want to fix only the returned fields and resubmit, so I don't redo verified data.

**Given** `fieldStates` show returned fields
**When** I call `POST /api/loans/:loanId/resubmit-fields { expectedVersion, fields: { … } }`
**Then** the backend checks `expectedVersion` (optimistic concurrency), rejects if the new asset's SHA-256 equals the returned asset's hash (`422 DUPLICATE_ASSET`), clears the returns, increments `version`, and appends audit.

**Failure:** stale version → `409 VERSION_MISMATCH`; duplicate asset → `422 DUPLICATE_ASSET`; returning a non-returnable field → `422 FIELD_NOT_RETURNABLE`.

---

## C9 — Customer submits bank details

**As an approved Customer**, I want to submit my disbursement bank account, so I can receive funds.

**Given** my loan is `approved` and KYC is verified
**When** I call `POST /api/loans/:loanId/bank { bankName, accountNumber (8–30), ifscCode (11) }`
**Then** the backend validates, writes the fields, sets `bankSubmittedAt`, appends audit.
**And** the loan remains `approved`, awaiting admin bank verification.

**Failure:** invalid IFSC → `422`; bank already verified (`423 LOAN_LOCKED`) → customer cannot overwrite verified bank.

---

## A4 — Admin returns or verifies bank details

**As an Admin**, I want to return wrong bank fields or verify correct ones.

### A4a — Return
`POST /api/admin/loans/:loanId/return-fields { fields:["accountNumber"], reason, note }` → `fieldStates`, `version++`, audit; customer corrects and resubmits (C8).

### A4b — Verify
**When** I call `POST /api/admin/loans/:loanId/verify-bank`
**Then** the backend sets `bankVerifiedBy/At` (immutable), appends audit, notifies the customer to e-sign.

**Failure:** no `bankSubmittedAt` → `409`; returnable-field mismatch → `422`.

---

## C10 — Customer reviews KFS and e-signs

**As an approved Customer with a verified bank**, I want to review the Key Fact Statement and e-sign via OTP, so my terms are legally frozen.

**Given** bank is verified
**When** I view the KFS (EMI, APR, total interest, total payable, schedule, nominee, referral) and call `POST /api/loans/:loanId/esign/consent`
**Then** the backend records consent.
**When** I complete OTP and call `POST /api/loans/:loanId/esign/verify-and-sign`
**Then** the backend generates the signed PDF, computes `sha256Hash`, freezes `agreedTerms` and `repaymentPlan` (principal = **disbursedAmount**), sets `isEsignCompleted: true`, stores `agreementPdfUrl`, `agreementSignedAt`, `agreementRef`, `esignEvidenceId`, `esignVerificationMode`, and appends audit (`ESIGN_COMPLETED`).

**Failure:** OTP wrong → `401`; bank not verified → `409`; already signed → `409 ALREADY_SIGNED`.

---

## A5 — Admin starts disbursement (step 1)

**As an Admin/Finance**, I want to start the payout, so the transfer can be made.

**Given** the loan is `approved` and e-signed
**When** I call `POST /api/admin/loans/:loanId/disbursement/start`
**Then** the backend sets `disbursementStartedAt`/`disbursementStartedBy` (locked), appends audit, notifies the customer that disbursement has started.

**Failure:** not e-signed → `409 ESIGN_REQUIRED`; already started → `409`.

---

## A6 — Admin confirms disbursement (step 2)

**As an Admin/Finance**, I want to confirm the transfer with UTR, proof, and amount, so the loan becomes `disbursed`.

**Given** disbursement has started
**When** I call `POST /api/admin/loans/:loanId/disbursement/confirm { utrNumber, disbursementProofUrl, disbursedAmount }`
**Then** the backend validates `disbursedAmount = requestedAmount − product-fixed charges`, sets `disbursedAt`, `disbursementConfirmedBy`, `utrNumber`, `disbursementProofUrl`, status → `disbursed`, appends audit, notifies the customer with amount + UTR.
**And** the EMI schedule is generated from **`disbursedAmount`** as principal.

**Failure:** amount mismatch → `422`; missing UTR/proof → `422`; not started → `409`.

---

## C11 — Customer pays EMI online (Razorpay)

**As a Customer**, I want to pay one or more EMIs via UPI, so my loan progresses to closure.

**Given** my loan is `disbursed`
**When** I select single or multiple EMIs and call `POST /api/payments/create-order`
**Then** the backend creates a Razorpay order, returns `orderId`/`qrId`/`upiIntentUrl`.
**When** I pay via a UPI app and the app polls `POST /api/payments/check-order-status`
**Then** on capture, the backend records `transactions`/`receipts`, allocates the payment **oldest-unpaid-first** in integer paise, and returns success.
**And** I see a payment success receipt (amount, instalments, loan ID, transaction ID, UTR).
**And** partial payments carry the shortfall forward; overpayment above total outstanding is rejected (`422 OVERPAYMENT`).

**Failure:** amount off beyond ₹2 tolerance → `422 AMOUNT_MISMATCH` (server still charges its computed amount); webhook signature invalid → `401`.

---

## G1 — Agent collects in the field

**As a Field Agent**, I want to see my portfolio (most overdue first) and record cash/online/UPI collections, so I can collect on assigned loans.

**Given** I am an authenticated agent with assigned loans
**When** I call `GET /api/collections/portfolio`
**Then** I get only loans where `assignedAgentId == uid`, ordered most-overdue-first.
**When** I record a collection (`POST /api/collections/cash | online-proof | upi/qr`)
**Then** the backend records a `receipts` doc, allocates oldest-first, and appends audit.

**Failure:** loan not assigned to me → `403`; overpayment → `422`.

---

## A7 — Admin manages handovers and reversals

**As an Admin**, I want to record agent cash handovers and reverse erroneous collections.

**When** I call `POST /api/collections/handovers` or `POST /api/collections/reversals`
**Then** the backend records `cash_handovers` or a reversal transaction, adjusts the ledger, and appends audit.
**And** `GET /api/collections/report` returns the reconciliation report.

---

## S1 — System overdue scan

**As the System**, I want to scan for overdue EMIs every 6 hours, so customers and admins are reminded.

**Given** the scheduled function runs
**When** `emiOverdueScan` finds instalments past due
**Then** it dispatches idempotent in-app notifications + PII-free FCM pushes to the customer (and admin inbox where configured), without duplicating already-sent reminders.

---

## S2 — System review SLA scan

**As the System**, I want to scan for applications breaching review SLAs every 60 minutes, so admins act promptly.

**Given** the scheduled function runs
**When** `reviewSlaScan` finds loans in `underReview`/`approved` beyond SLA
**Then** it writes `admins/{uid}/inbox/{eventId}` and sends a PII-free push.

---

## S3 — System closes the loan

**As the System**, I want to close the loan automatically when all instalments are paid.

**Given** the ledger shows all instalments paid in full
**When** the last payment is allocated
**Then** the backend sets status → `closed`, `closedAt`, releases `loan_locks/{uid}`, appends audit (`loan_closed`), and notifies the customer.
**And** the customer may apply for a new loan (subject to reapply rules).

---

## Cross-cutting acceptance criteria (apply to all stories)

1. **Backend-only writes** — Flutter never writes Firestore; all mutations via `/api/*`.
2. **Idempotency** — every POST honours `Idempotency-Key`; retries return the original result.
3. **Audit** — every transition appends an immutable `audit_events` entry.
4. **PII-free device events** — `device_events` stores technical facts only.
5. **Version guard** — return/resubmit uses `expectedVersion`; stale → `409 VERSION_MISMATCH`.
6. **Lock lifecycle** — acquired at C5; released at A3b (reject) or S3 (close).
7. **Rate limits** — customer and admin limiters apply as per Phase 1.
8. **Notifications** — PII-free push; full text in-app; deep links without PII in query strings.
9. **Nominee/referral** — appear on KFS and signed agreement; nominee returnable, referral not.
10. **Server authority** — client predictions never override server decisions; `403/409/422` trigger a client re-sync.

---

## Happy-path narrative

Admin publishes a product with 3/6/12-month tiers at 12/14.5/18% flat → Customer picks 6 months @ ₹50,000, enters income, nominee (spouse), and a referral (OTP verified) → submits (loan `underReview`, lock held) → submits biodata + Aadhaar/PAN/selfie/signature → Admin approves KYC (`approved`) → Customer submits bank → Admin verifies bank → Customer reviews KFS + e-signs via OTP (terms frozen, principal = disbursed amount) → Admin starts payout, then confirms with UTR + proof (`disbursed`) → Customer pays EMIs via Razorpay (or an agent collects) → last instalment paid → `closed`, lock released, customer can apply again.

---

## Gaps against the built server

Checked 2026-12-02 against `server/src/loans/*` and [loan-server-reference.md](loan-server-reference.md).

### Decisions (2026-12-02)

| # | Story said | Decision | Where |
|---|---|---|---|
| D1 | EMI principal = `disbursedAmount` (A6, C10; design report §10.2). | **Keep the server pricing.** Interest and EMIs are on the requested principal, and charges come out of the payout (₹10,000 @ 30% → repays ₹13,000, receives ₹9,450). Design report §10.1–10.2 are marked superseded. | `server/src/finance/pricing.js` |
| D2 | C6: a separate biodata step. | **Dropped.** Biodata comes from the onboarding profile (`users/{uid}`: name, DOB, gender, email, phone, address). Staff see it as `applicant` on `GET /api/admin/loans/:id`. The story's 21–80 age rule is checked at apply (`403 AGE_NOT_ELIGIBLE`; `policy.minApplicantAge`/`maxApplicantAge`). | `adminLoans.service.js`, `application.service.js` |
| D3 | A1/C2: `allowedAmounts` chips. | **Chips added** as `amountChipsPaise`: optional, at most 8, each a step between min and max, stored sorted. They are quick picks; the slider still allows any step. `logoUrl` is not added. | `products.service.js` |

### Still open

| # | Story says | Server does | Impact |
|---|---|---|---|
| D4 | C11/G1: overpayment is rejected with `422`. | Same. | Stage 5 review finding F2: once money has been captured, rejecting it means a manual refund. |

### Naming only (Flutter must follow the server)

| Story | Server |
|---|---|
| Statuses `underReview / approved / disbursed / closed / rejected` | `UNDER_REVIEW / APPROVED / ACTIVE / CLOSED / REJECTED` + `CANCELLED` (withdraw before signing). A reversal can reopen `CLOSED` → `ACTIVE`. |
| `POST /api/loans/applications` | `POST /api/loans` (plus `POST /api/loans/quote` for the C2 estimate) |
| `/documents` | `/uploads/sign` + `/kyc` (`/biodata` dropped, see D2) |
| `allowedAmounts` | `amountChipsPaise` |
| `/resubmit-fields`, `/return-fields`, `/clear-fields` | `/resubmit`, `/return`, `/clear-return` |
| `/verify-kyc` | `/approve` |
| `/esign/consent`, `/esign/verify-and-sign` | `GET /kfs` + `/esign/start`, `/esign/verify` (signs the `kfsHash`) |
| `/api/payments/create-order`, `/check-order-status` | `POST /api/loans/:id/payments/order`; capture via webhook |
| `/api/collections/*` | `/api/agent/portfolio`, `/api/agent/payments/cash`, `/api/agent/handovers`; admin `/handovers/:id/confirm`, `/payments/:id/reverse` |
| Cloudinary uploads | Firebase Storage, private bucket, signed URLs |
| `private/kyc` sub-document | `loan_pii/{loanId}` (envelope-encrypted) |
| "Every POST requires Idempotency-Key" | Honoured on every POST; **required** only on apply, product create and agent cash |
| Overdue scan every 6 h; amounts in rupees; rates in % | `markOverdue` hourly; `*Paise`; `flatRateBps` (total for the tenure) |
