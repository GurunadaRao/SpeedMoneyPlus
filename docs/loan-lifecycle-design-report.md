# SpeedMoney — Phase 2: Loan Lifecycle — Full End-to-End Design Report

**Version:** 1.1 (Final — all decisions locked)  
**Date:** 2026-12-01  
**Scope:** Loan Products (admin-authored) → Loan Application (with nominee + OTP-verified referral) → 11-stage lifecycle → Bi-directional KYC/Bank/Nominee returns → EMI engine → Repayment & closure  
**Prerequisite:** Phase 1 (Auth + Account Onboarding) complete — customer is `active`, onboarded, account exists.  
**Stack:** Flutter (UI only — no business logic) · Node.js/Express (all logic) · Firebase (Auth + Firestore) · Cloudinary (object storage)  
**Status:** All decisions locked. Ready for implementation.

---

## Table of Contents

1. Executive Summary
2. Principles (SOLID)
3. Loan Products (admin-authored)
4. Loan Application Flow (with nominee + referral)
5. Nominee
6. Referral (OTP-verified)
7. Loan Status FSM
8. 11-Stage Lifecycle
9. Bi-directional Returns (KYC / Bank / Nominee)
10. EMI Engine (flat-rate, integer paise)
11. Backend API Surface
12. Firestore Schema
13. Flutter Structure & Responsibility Boundary
14. Audit, Notifications, Retention
15. Locked Decisions
16. What This Design Guarantees
17. Next Artifacts

---

## 1. Executive Summary

This report consolidates the complete design for SpeedMoney's **loan lifecycle**: admin-authored loan products with per-tenure flat interest rates, a 2-step loan application (now including **nominee** and **OTP-verified referral**), an explicit 5-state loan FSM, the 11-stage lifecycle from apply to closure, a **bi-directional return engine** for KYC documents, bank details, and nominee fields, a server-authoritative **flat-rate EMI engine**, and online/agent repayment.

It maps the archived prototype onto the Phase 1 architecture: **top-level collections, backend-only writes, SOLID services, thin Flutter client, full audit trail, PII-free device events.**

Out of scope: post-closure servicing, legal/NPA workflows, write-offs, referral rewards.

---

## 2. Principles (SOLID, applied)

| Principle | Application |
|---|---|
| **S**ingle Responsibility | One screen = one concern; one endpoint = one use case; `LoanProductService`, `LoanApplicationService`, `NomineeService`, `ReferralService`, `ReturnEngine`, `EmiService`, `LedgerService` are separate. |
| **O**pen/Closed | Lifecycle stages are registered handlers; returnable fields are declared in a versioned schema registry — adding a field/step is configuration, not a code rewrite. |
| **L**iskov | `ProofVerifier` (`Msg91Verifier`, `EmailVerifier`) reused for referral OTP; `ReturnableFieldPolicy` implementations per step are interchangeable. |
| **I**nterface Segregation | Flutter repositories per domain (`ProductRepository`, `LoanRepository`, `NomineeRepository`, `ReferralRepository`, `PaymentRepository`). Backend: thin controllers, capability services. |
| **D**ependency Inversion | Controllers depend on interfaces (`ILoanApplicationRepo`, `IEmiCalculator`, `IReturnEngine`), not concrete Firestore/Razorpay clients — enables emulator tests and Dart↔Node parity tests. |

**Flutter state management:** Riverpod, mirroring server state only.

---

## 3. Loan Products (admin-authored)

### 3.1 Schema — `loan_products/{productId}`

```jsonc
{
  "productId": "lp_01",
  "title": "Salary Advance",
  "description": "…",
  "logoUrl": "<cloudinary>",
  "status": "active",                  // active | inactive | draft
  "isLive": true,                      // gates customer visibility

  // amount controls
  "minAmount": 10000,
  "maxAmount": 200000,
  "amountInterval": 10000,             // slider snap
  "allowedAmounts": [10000, 25000, 50000, 100000],

  // tenure + pricing tiers (flat-rate per tenure)
  "tenureTiers": [
    { "tenureMonths": 3,  "interestRate": 12.0 },
    { "tenureMonths": 6,  "interestRate": 14.5 },
    { "tenureMonths": 12, "interestRate": 18.0 }
  ],
  "allowBiweekly": true,

  // optional caps / thresholds
  "maxAmountHighValue": 100000,
  "assetDocumentThreshold": 50000,

  "createdBy": "admin_uid",
  "createdAt": "<ts>", "updatedAt": "<ts>",
  "schemaVersion": 1
}
```

**Key design:** interest rate is **per tenure tier** (flat rate), not a single annual rate. Each tier carries its own `interestRate`; the tier's tenure is the only tenure available within that tier.

### 3.2 Validation (server-enforced)

- `minAmount ≤ maxAmount`; `amountInterval > 0`.
- Every `allowedAmounts` ∈ `[min, max]` and a multiple of `amountInterval`.
- `tenureTiers` non-empty; each `tenureMonths > 0`, `interestRate > 0`; sorted ascending; no duplicate tenure.
- `assetDocumentThreshold ≤ maxAmount`.
- Admin-only writes; customer reads only `status == 'active' && isLive == true`.

### 3.3 Admin UI (sm-admin)

- CRUD list + form: title, description, logo upload, status/isLive toggle, amount controls, tenure-tier editor (add/remove rows), biweekly toggle, thresholds.
- Validation as above (server + client UX).
- "How customers see this" preview.

### 3.4 Customer UI (sm-customer)

- Home carousel (featured) + catalog grid (`/portal/products`).
- Product card: title, "Up to ₹X", logo/fallback, tap → apply with `productId` prefilled.

### 3.5 Product versioning

In-flight loans **snapshot** their product terms at apply time (`loan.productSnapshot`), so catalog edits never retroactively change an in-flight loan's rates/tenure.

---

## 4. Loan Application Flow (2-step + nominee + referral)

### 4.1 Step 1 — Loan & Tenure

- Pick product (or query params).
- Requested amount: slider snapped to `amountInterval`, or `allowedAmounts` chips; bounded `[min, max]`.
- Tenure: pick one **tenure tier** card (only tiers defined for the product).
- Frequency: biweekly if `allowBiweekly` (15-day) else monthly.
- Live estimated repayment box: EMI, total interest, total payable, instalment count, **APR** (server-computed; see §10.3).

### 4.2 Step 2 — Income, Employment, Nominee, Referral

- Employment type: `salaried | self_employed | micro_enterprise | agriculture`.
- Monthly net income ≥ `app_config/lending.minMonthlyIncome`.
- Employer/business/farm name (min 2 chars), address (min 5 chars).
- **Nominee:** name (≥3), phone (10-digit), **relationship (required enum)**.
- **Referral (optional):** phone → OTP to referral number → customer enters OTP → verified.

### 4.3 Referral OTP flow (captured at apply time, verified before submit)

1. Customer enters referral phone on Step 2.
2. Client → `POST /api/referrals/start` (no `loanId` yet):
   - Backend validates phone distinctness (≠ applicant, ≠ nominee), sends OTP to referral number (MSG91), creates `referrals/{refId}` (`status: pending`, `referredLoanId: null`) + `auth_proofs` (TTL 10 min). Returns `referralId`.
3. Customer enters OTP → `POST /api/referrals/verify` (`{ referralId, otp }`):
   - Consumes proof; `referrals/{id}` → `verified`; returns `referralId` (unattached).
4. On loan submit → `POST /api/loans/applications` includes `{ nominee, referralId? }`:
   - **Transaction:** create `loan_applications/{loanId}` (`underReview`, `version: 1`, `biodataSubmittedAt`, `productSnapshot`, `nominee`, `referral` if provided), create `loan_locks/{uid}`, link `referrals/{refId}.referredLoanId`/`referredUid`, audit, device event.
   - Returns `{ loanId }`.
5. If referral skipped/not verified → loan submits with `referral: null` (optional).

**Edge cases:**
- OTP expired → `410 REFERRAL_OTP_EXPIRED`; restart `/referrals/start` (resendCount++, max 3). Unattached `pending/expired` referrals TTL-purged after 24h.
- Referral phone == applicant/nominee → `422 INVALID_REFERRAL_PHONE`.
- `referralId` not `verified` at submit → `422 REFERRAL_NOT_VERIFIED`.
- Referral phone matches existing customer → `referrerUid` set.

### 4.4 Submit — atomic

- Client calls `POST /api/loans/applications` (backend-only write; **no direct Firestore write** — this differs from the prototype's client batch).
- Backend:
  1. Validates product live, amount in range, tenure matches a tier, income ≥ min, nominee valid, referral verified (if present).
  2. **Single-open-loan check:** create-if-absent `loan_locks/{uid}`; if exists → `409 ACTIVE_LOAN_EXISTS`.
  3. **One transaction** (see §4.3 step 4).
- **Idempotency-Key** required (replaces the prototype's client-side `_attemptId`).

**Why backend-only:** consistent with Phase 1 decision #2; Firestore rules stay `allow write: if false` for `loan_applications`; auditable and simpler than partial client writes.

---

## 5. Nominee

### 5.1 Schema — on `loan_applications/{loanId}`

```jsonc
"nominee": {
  "name": "…",                                       // min 3 chars
  "phone": "+91XXXXXXXXXX",                          // 10-digit, E.164
  "relationship": "spouse|parent|sibling|friend|other",  // REQUIRED
  "addedAt": "<ts>",
  "phoneVerified": false                             // not OTP-verified (locked decision)
}
```

### 5.2 Rules
- **Relationship is required** (enum).
- Nominee phone **must differ** from applicant phone and from referral phone.
- Nominee phone is **not** OTP-verified.
- Captured at apply (Step 2); editable later **only via the return engine** (admin returns → customer resubmits).
- Appears in admin underwriting view, KFS, and signed agreement PDF.
- Used as the contact for default/closure communications.

### 5.3 Validation matrix

| Rule | Enforced |
|---|---|
| `nominee.relationship` ∈ enum | ✅ required |
| `nominee.name` ≥ 3 chars | ✅ |
| `nominee.phone` ≠ applicant phone | ✅ |
| `nominee.phone` ≠ `referral.phone` | ✅ |
| Nominee OTP verification | ❌ not required |

---

## 6. Referral (OTP-verified)

### 6.1 Schema — `referrals/{referralId}` (top-level collection)

```jsonc
{
  "referralId": "ref_01",
  "referrerPhone": "+91XXXXXXXXXX",
  "referrerUid": null,            // filled if phone matches an existing customer
  "referredLoanId": null,         // linked at loan submit
  "referredUid": "cust_uid",
  "status": "pending|verified|expired|rejected",
  "otpProofId": "prf_09",         // retained for audit (hash only in audit_events)
  "resendCount": 0,               // capped at 3
  "verifiedAt": null,
  "createdAt": "<ts>", "updatedAt": "<ts>",
  "schemaVersion": 1
}
```

### 6.2 Loan field

```jsonc
"referral": {
  "phone": "+91XXXXXXXXXX",
  "referralId": "ref_01",
  "verified": true,
  "verifiedAt": "<ts>"
} | null
```

### 6.3 Rules
- Optional; if provided, **OTP-verified before loan submit**.
- Referral phone: any valid Indian mobile (need not be an existing customer).
- 10-minute OTP TTL; **max 3 resends**.
- **No reward logic** in this phase — capture + verify only.
- OTP proof retained (`otpProofId`); only a hash is written to `audit_events`.
- Appears in KFS and signed agreement PDF.
- Referral is **not returnable** (already verified).

---

## 7. Loan Status FSM

### 7.1 Statuses

```
underReview → approved → disbursed → closed
     │            │
     └── rejected └── (returns loop within underReview/approved)
```

| Status | Meaning | Open? |
|---|---|---|
| `underReview` | Submitted; biodata/docs pending or admin reviewing | yes |
| `approved` | KYC verified; bank/e-sign/disbursement pending | yes |
| `rejected` | Admin rejected (terminal) | no |
| `disbursed` | Money sent; repayment ongoing | yes (until closed) |
| `closed` | All instalments paid (terminal) | no |

**Open-loan definition (for the lock):** `underReview`, `approved`, `disbursed`. `rejected` and `closed` release `loan_locks/{uid}`.

### 7.2 Transitions (admin/system-gated)

| From | To | Trigger | Guard |
|---|---|---|---|
| — | `underReview` | Customer submit | product live, amount/tenure valid, lock absent |
| `underReview` | `approved` | Admin verify-KYC | `documentsVerifiedAt` set (immutable) |
| `underReview` | `rejected` | Admin reject | `adminRemarks` required; lock released |
| `approved` | `disbursed` | Admin 2-step confirm | `disbursementStartedAt`, `isEsignCompleted`, `disbursedAt`, `disbursementConfirmedBy` |
| `disbursed` | `closed` | Ledger | all instalments paid; lock released |

### 7.3 Rejection & reapply

- Rejection is terminal for the loan (`rejected`, lock released).
- **Reapply allowed** after a cooldown (`app_config/lending.reapplyCooldownDays`, recommended 30) with a max attempt cap (recommended 3) — decision #5 of §15.

---

## 8. 11-Stage Lifecycle

| # | Stage | Status | Actor | Key writes (backend-only) |
|---|---|---|---|---|
| 1 | Apply & terms (incl. nominee + referral) | `underReview` | Customer | `loan_applications/{id}` + `loan_locks/{uid}` (txn); referral link |
| 1.2 | Biodata | `underReview` | Customer | biodata fields, `biodataSubmittedAt` |
| 1.3 | KYC docs + selfie | `underReview` | Customer | Cloudinary uploads; `private/kyc` (full Aadhaar/PAN); masked on parent; `documentsSubmittedAt` |
| 2 | Selective return | `underReview` | Admin → backend | `fieldStates`, `version++`, `hasActiveReturns`, `audit_events`; Cloudinary delete (retry) |
| 3 | Re-upload | `underReview` | Customer → backend | `resubmit-fields` (`expectedVersion` + SHA-256) |
| 4 | KYC verify + approve | `approved` | Admin | `documentsVerifiedBy/At` (immutable), `status: approved` |
| 5 | Bank entry | `approved` | Customer | `bankName`, `accountNumber`, `ifscCode`, `bankSubmittedAt` |
| 6–7 | Bank review/return | `approved` | Admin/Customer | same return engine |
| 8 | Bank verify | `approved` | Admin | `bankVerifiedBy/At` |
| 9 | KFS + OTP e-sign | `approved` | Customer → backend | consent; `/api/loans/:id/esign/verify-and-sign`; PDF hash, frozen `agreedTerms`/`repaymentPlan`, `isEsignCompleted` |
| 10 | 2-step disbursement | `disbursed` | Admin | `disbursementStartedAt/By`; then `disbursementProofUrl`, `utrNumber`, `disbursedAmount`, `disbursedAt`, `disbursementConfirmedBy` |
| 11 | EMI repayment & closure | `closed` | Customer/Agent/backend | payments/collections; ledger oldest-first; all paid → `closed`, `closedAt`, lock released |

**Ownership:** all writes via `/api/*` (backend Admin SDK). Flutter reads + calls APIs only.

---

## 9. Bi-directional Returns (KYC / Bank / Nominee)

### 9.1 Returnable field registry — `schemas/loan_phase_schema/versions/{ver}`

| Step | Returnable fields |
|---|---|
| `documents` | `aadhaarNumber`, `aadhaarDoc`, `panNumber`, `panDoc`, `selfie`, `signature`, `assetDoc` |
| `bank` | `bankName`, `accountNumber`, `ifscCode` |
| `nominee` | `nomineeName`, `nomineePhone`, `nomineeRelationship` |
| `biodata`, `agreement`, `payout`, `referral` | **not returnable** |

### 9.2 API contract

**Admin return:**
```
POST /api/admin/loans/:loanId/return-fields
{
  "fields": ["aadhaarDoc", "panDoc"],
  "reason": "Aadhaar image blurry",
  "note": "Please re-upload a clearer photo"
}
```
- Backend: `fieldStates[field] = {status:'returned', reason, note, by, at}`; `version++`; `hasActiveReturns:true`; `activeReturnedFieldIds:[...]`; audit; Cloudinary delete post-commit (retry queue).

**Customer resubmit:**
```
POST /api/loans/:loanId/resubmit-fields
{
  "expectedVersion": 4,
  "fields": {
    "aadhaarDoc": { "url": "...", "sha256": "..." }
  }
}
```
- Version match; SHA-256 anti-duplicate (reject if same hash as returned asset); clear return; `version++`; audit.

**Admin clear:**
```
POST /api/admin/loans/:loanId/clear-fields
{ "fields": ["aadhaarDoc"] }
```

### 9.3 Bi-directional guarantee
- Return is **admin-initiated only** (customer cannot "return" to admin).
- Resubmit is **customer-initiated only** (admin cannot resubmit on customer's behalf).
- Both directions are **version-guarded, idempotent, audited**.
- Backend-managed keys (`version`, `fieldStates`, `hasActiveReturns`, `activeReturnedFieldIds`, `lastReturnedAt`) are **server-only**; client writes never include them.

---

## 10. EMI Engine (flat-rate, integer paise)

> **Superseded (decided 2026-12-02): §10.1 and §10.2 no longer apply.** The rule that was built and agreed is in [loan-server-reference.md §4](loan-server-reference.md) and `server/src/finance/pricing.js`:
> - The tier rate is the **total** flat rate for the whole tenure, not an annual rate: `interest = principal × flatRate`. ₹10,000 @ 30% for 6 months → ₹3,000 interest, ₹13,000 total.
> - Instalments are `total ÷ n`. Leftover paise go one each to the **first** instalments, not to the last one.
> - Interest and EMIs are based on the **requested principal**. Charges are deducted from the payout (net = principal − charges), and the APR is computed on the net amount.
>
> §10.3 (APR disclosure) still applies. §10.4's Dart package does not exist; the server is the only calculator.

### 10.1 Formula (superseded — see note above)

```
totalInterestPaise = round(principalPaise × annualRatePercent / 100 × tenureMonths / 12)
monthlyEmiPaise    = round((principalPaise + totalInterestPaise) / tenureMonths)
finalInstalment    = totalPayable − sum(previous instalments)   // absorbs rounding
```

- Integer paise throughout; final instalment absorbs remainder so total matches to the paisa.
- **Biweekly:** `2 × tenureMonths` instalments; each = half monthly EMI; final biweekly instalment absorbs remainder; due days alternate `emiDueDay` / `emiDueDay + 15`.
- **`interestRate > 0` mandatory** in `emiService`, `repaymentLedger`, `paymentController`, `esignService` (no fallback) — per PRD §4.
- **Server is authoritative**: client `clientAmount` validated with `EMI_TOLERANCE_RUPEES` (₹2); Razorpay charged the server-computed `payableAmount`.
- **Allocation:** oldest unpaid first; partial payments carry shortfall; overpayments above total outstanding rejected.

### 10.2 EMI principal (superseded — EMIs are on the requested principal)

~~**EMI principal = `disbursedAmount`**~~ (customer repays what they received). Charges are disclosed in the KFS. This must be locked before e-sign freezes `repaymentPlan`.

### 10.3 APR disclosure

The flat-rate formula over the whole tenure is **not** an APR. The customer-facing estimated-repayment box and KFS must show **APR** (annualized cost) computed server-side, alongside EMI, total interest, and total payable.

### 10.4 Shared core

`FlatRateEmiCalculator` exists in `backend/src/finance/` and `packages/sm_loan_core/`. Contract tests in `sm_loan_core` pin the exact formula (e.g., `₹10,000 @ 30% flat for 6m → ₹3,000 interest, ₹13,000 total, ₹2,166.67 EMI`). Add backend parity tests with the Dart implementation.

---

## 11. Backend API Surface

### 11.1 Customer

| Method | Path | Purpose |
|---|---|---|
| GET | `/api/loans/products` | list live products |
| POST | `/api/referrals/start` | send OTP to referral number (pre-loan) |
| POST | `/api/referrals/verify` | verify OTP → `referrals.verified` |
| POST | `/api/loans/applications` | create application (atomic; nominee + referralId) |
| GET | `/api/loans/:loanId` | read loan (owner) |
| PATCH | `/api/loans/:loanId/biodata` | save biodata |
| POST | `/api/loans/:loanId/documents` | register uploaded doc refs |
| POST | `/api/loans/:loanId/bank` | submit bank details |
| PATCH | `/api/loans/:loanId/nominee` | edit nominee **only if returned** |
| POST | `/api/loans/:loanId/resubmit-fields` | resubmit returned fields (`expectedVersion` + SHA-256) |
| POST | `/api/loans/:loanId/esign/consent` | record KFS consent |
| POST | `/api/loans/:loanId/esign/verify-and-sign` | OTP e-sign |
| GET | `/api/loans/:loanId/summary` | repayment summary |
| POST | `/api/payments/create-order` / `verify-payment` / `check-order-status` | Razorpay |
| POST | `/api/payments/webhook` | HMAC verified |

### 11.2 Admin

| Method | Path | Purpose |
|---|---|---|
| GET/POST/PATCH/DELETE | `/api/admin/loan-products` | CRUD catalog |
| GET | `/api/admin/loans` | queue (filter status) |
| POST | `/api/admin/loans/:loanId/return-fields` | selective return (docs/bank/nominee) |
| POST | `/api/admin/loans/:loanId/clear-fields` | clear return |
| POST | `/api/admin/loans/:loanId/verify-kyc` | approve KYC → `approved` |
| POST | `/api/admin/loans/:loanId/reject` | `{ adminRemarks }` → `rejected` |
| POST | `/api/admin/loans/:loanId/verify-bank` | bank verified |
| POST | `/api/admin/loans/:loanId/disbursement/start` | step 1 |
| POST | `/api/admin/loans/:loanId/disbursement/confirm` | step 2 (UTR, proof, amount) |

All admin routes inherit `adminLimiter` (60/15m) + `verifyAdminAuth`.

### 11.3 Agent (collections)

Per PRD §6: `POST /cash`, `POST /online-proof`, `POST /upi/qr`, `GET /portfolio`, `GET /mine`; admin `POST /handovers`, `GET /report`, `POST /reversals`.

**All POSTs accept `Idempotency-Key`. All writes backend-only.**

---

## 12. Firestore Schema

```
loan_products/{productId}                       ← admin-authored catalog
loan_applications/{loanId}                      ← core loan record (backend writes)
loan_applications/{loanId}/private/kyc          ← full Aadhaar/PAN (backend writes)
loan_applications/{loanId}/field_returns/{id}   ← append-only return history
loan_locks/{uid}                                ← single-open-loan mutex
referrals/{referralId}                          ← referral + OTP proof link
payment_attempts/{id}, transactions/{id}, receipts/{id}
webhook_events/{id}, idempotency/{key}
cash_handovers/{id}
audit_events/{eventId}, device_events/{uid}/{eventId}
schemas/loan_phase_schema/versions/{ver}        ← returnable-field definitions
app_config/lending                              ← min income, reapply cooldown, etc.
```

**Write ownership:** backend-only for all loan collections (rules `allow write: if false`; owner read where appropriate). This extends the Phase 1 rule to Phase 2.

---

## 13. Flutter Structure & Responsibility Boundary

### 13.1 Structure

```
lib/features/products/
  data/ product_repository.dart
  domain/ product_notifier.dart
  presentation/ catalog_screen.dart product_card.dart

lib/features/loan/
  data/ loan_repository.dart nominee_repository.dart referral_repository.dart
  domain/ loan_apply_notifier.dart loan_status_notifier.dart
  presentation/ apply_step1_screen.dart apply_step2_screen.dart
                biodata_screen.dart documents_screen.dart bank_screen.dart
                esign_screen.dart disbursement_screen.dart emi_screen.dart

lib/features/payments/
  data/ payment_repository.dart
  domain/ payment_notifier.dart
  presentation/ razorpay_sheet.dart receipts_screen.dart
```

### 13.2 Responsibility boundary (locked — same as Phase 1)

| Flutter SHOULD do | Flutter MUST NOT do |
|---|---|
| Render UI, forms, schedules, receipts | Decide loan status transitions |
| Collect input; Play Services hints | Enforce return/resubmit rules |
| Client-side UX validation | Compute EMI/APR authoritatively |
| Local device capability (camera, biometric, UPI intent) | Write Firestore directly |
| State mirroring (Riverpod) | Decide amount/tenure eligibility |
| Navigation from server state | Any financial logic |

**Rule:** *Flutter may predict the outcome for UX; the backend decides the outcome for truth.* On disagreement, server wins; client re-syncs.

---

## 14. Audit, Notifications, Retention

- **Audit (`audit_events`):** every transition — `loan_submitted`, `referral_verified` (hash only), `return_requested`, `return_resubmitted`, `kyc_verified`, `loan_rejected`, `bank_verified`, `esign_completed`, `disbursement_started`, `disbursement_confirmed`, `payment_recorded`, `loan_closed`. Immutable.
- **Notifications:** customer notified on return, approval, rejection, disbursement, payment success; admin notified on new application (via `onLoanWritten`), SLA breaches (`reviewSlaScan`), overdue (`emiOverdueScan`). PII-free push payloads; full text in-app.
- **Retention:** loans retained per statutory requirement; `referrals` retained for audit; abandoned `pending` referrals TTL-purged after 24h; Cloudinary returned assets deleted post-commit (retry queue for DPDP compliance).

---

## 15. Locked Decisions (all)

### Phase 2 core
| # | Decision | Locked value |
|---|---|---|
| 1 | Interest model | **Per-tenure tier flat rate** |
| 2 | Apply write path | **Backend API (atomic txn)**, not client batch |
| 3 | EMI principal | **`disbursedAmount`** |
| 4 | Disbursement charges | **Product-fixed** (deducted per product config) |
| 5 | Reapply after rejection | **Yes; 30-day cooldown; max 3 attempts** |
| 6 | APR disclosure | **Yes** (apply estimate + KFS) |
| 7 | Asset-document threshold | **Per product** (global default fallback) |
| 8 | Product edit while loans in flight | **Allowed; loans snapshot product terms** |
| 9 | Admin reject requires remarks | **Yes** |
| 10 | Cloudinary delete retry | **Yes — scheduled retry queue** |

### Nominee / Referral / Returns
| # | Decision | Locked value |
|---|---|---|
| 11 | Nominee relationship | **Required** |
| 12 | Nominee OTP-verified | **No** |
| 13 | Nominee phone ≠ referral phone | **Yes — distinct** |
| 14 | Nominee returnable by admin | **Yes** |
| 15 | Referral capture timing | **Alongside nominee (apply Step 2); OTP verified before submit** |
| 16 | Referral OTP TTL / resend | **10 min; max 3 resends** |
| 17 | Referral reward logic now | **No** |
| 18 | Referral phone must be existing customer | **No** |
| 19 | Store referral OTP proof for audit | **Yes** (`otpProofId`; hash in audit) |
| 20 | Nominee + referral on KFS/agreement | **Yes** |

**Editable-via-return field allow-list:** documents (Aadhaar/PAN/selfie/signature/asset), bank (name/account/IFSC), nominee (name/phone/relationship).  
**Never returnable:** biodata, agreement, payout, referral, phone, email, `accountStatus`.

---

## 16. What This Design Guarantees

- **Admin-authored products** with per-tenure flat rates; validated server-side; versioned so in-flight loans are immune to catalog edits.
- **Atomic application** via backend API + `loan_locks`; idempotent; nominee + verified referral linked in the same transaction.
- **Explicit 5-state loan FSM** with rejection path, reapply cooldown, and lock release.
- **Nominee** captured at apply (relationship required, not OTP-verified, returnable).
- **Referral** OTP-verified before submit; stored on loan + `referrals`; any Indian mobile; proof retained; 10-min TTL, 3 resends; no rewards.
- **Phone distinctness**: applicant ≠ nominee ≠ referral.
- **Bi-directional returns** for docs, bank, and nominee; version-guarded, SHA-256 anti-duplicate, audited, Cloudinary cleanup with retry.
- **Server-authoritative EMI** (integer paise, final-instalment remainder, principal = disbursed amount, APR disclosed).
- **Backend-only writes** everywhere; Flutter is view + input + state mirror.
- **Full audit** (`audit_events`) + PII-free `device_events`; notifications via existing triggers/scans.
- **Nominee + referral on KFS and signed agreement PDF.**

---

## 17. Next Artifacts (on confirmation)

1. Loan FSM diagram + transition table (Mermaid), including nominee/referral at apply.
2. `loan_products`, `nominee`, `referral` zod schemas + payload examples.
3. `POST /api/loans/applications` full payload + txn pseudocode (with referral link).
4. Referral OTP start/verify specs + edge-case matrix.
5. EMI/APR calculator spec + Dart↔Node parity tests.
6. Return-engine registry update (nominee fields) + resubmit validation.
7. Firestore rules for `loan_products`, `loan_applications`, `loan_locks`, `referrals`.
8. Cloud Function specs: `onLoanWritten`, `emiOverdueScan`, `reviewSlaScan`, Cloudinary retry.
9. KFS/agreement PDF field additions (nominee + referral).
10. Test plan mapping to the 273-test backend suite + emulator E2E.

---

**End of Phase 2 Report v1.1.** All decisions locked. Ready to proceed to the artifacts in §17.
