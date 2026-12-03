# SpeedMoney Plus — Target Modules Architecture

This document defines the target modules, responsibilities, routes, data ownership, and cross-module contracts across all SpeedMoney Plus applications (`customer`, `agent`, `admin`, and `server`).

All implementations must follow the SOLID principles and Flutter/Node standards defined in `AGENTS.md`.

---

## 1. Customer App (`customer/` — `in.speedmoney.customer`)

| Module | Path | Purpose & Key Responsibilities | Primary Routes | Key Collections / APIs |
| --- | --- | --- | --- | --- |
| **Core** | `lib/core/` | AppConfig (`.env`), Material 3 theme, Riverpod core providers (`firebaseAuthProvider`, `firestoreProvider`, `currencyFormatterProvider`), GoRouter auth/lock guards, `ApiClient` | `/splash` | `.env`, `FirebaseAuth`, `FirebaseFirestore` |
| **Splash** | `lib/features/splash/` | Animated brand opening screen (`SpeedMoney Plus`) and session bootstrap | `/splash` | `appSessionProvider` |
| **Auth** | `lib/features/auth/` | Mobile OTP sign-in/sign-up, OTP verification, session state | `/login`, `/otp-verify` | `FirebaseAuth`, `POST /auth/*` |
| **Onboarding** | `lib/features/onboarding/` | Multi-step customer onboarding (mobile, email, bio-data, address, biometric setup) | `/onboarding` | `users/{uid}`, `/onboarding/*` |
| **Security** | `lib/features/security/` | Biometric / device screen-lock enforcement and unlock flow | `/lock` | `SharedPreferences`, `local_auth` |
| **Home** | `lib/features/home/` | Personalized greeting header, promo/active-loan carousel, featured loan products grid, pull-to-refresh | `/dashboard` | `users/{uid}`, `loan_products`, `banners` |
| **Products** | `lib/features/products/` | Live loan product catalog, `TenureTier` & `allowedAmounts` browsing, single-loan policy guard | `/products` | `loan_products` (`status == 'active'`), `loan_locks/{uid}` |
| **Loan Application & Lifecycle** | `lib/features/loan/` | 2-step application form, active loans list, loan detail, and 5 lifecycle stages (Bio-Data, KYC Docs + Live Selfie, Bank Account, KFS + OTP e-Sign, Payout/Disbursement) | `/apply`, `/loans`, `/loans/:id`, `/loans/:id/biodata`, `/loans/:id/documents`, `/loans/:id/bank`, `/loans/:id/agreement`, `/loans/:id/disbursement` | `loan_applications/{id}`, `loan_locks/{uid}`, `POST /documents/upload`, `POST /esign/*` |
| **Repayments** | `lib/features/repayment/` | EMI summary, monthly/biweekly schedule, single & multi-EMI Razorpay UPI checkout, PDF payment receipts | `/repayments` | `GET /loans/:id/summary`, `POST /razorpay/*`, `receipts` |
| **Profile** | `lib/features/profile/` | Customer profile, KYC summary, bank details, security lock toggle, sign-out | `/profile` | `users/{uid}` |
| **Notifications** | `lib/features/notifications/` | In-app notification center & FCM permission/token registration | `/notifications` | `notifications`, `FCM` |

---

## 2. Agent App (`agent/` — `in.speedmoney.agent`)

| Module | Path | Purpose & Key Responsibilities | Primary Routes | Key Collections / APIs |
| --- | --- | --- | --- | --- |
| **Core & Splash** | `lib/core/`, `lib/features/splash/` | AppConfig (`SpeedMoney Plus Agent`), Teal Material 3 theme, Riverpod providers, GoRouter guards, animated splash | `/splash`, `/login`, `/lock` | `.env`, `FirebaseAuth` |
| **Agent Dashboard** | `lib/features/dashboard/` | Daily origination targets, assigned applications, collection summary | `/dashboard` | `loan_applications`, `collections` |
| **Leads & Assisted KYC** | `lib/features/leads/` | Field customer lead capture, KYC document assistance, status tracking | `/leads` | `leads`, `loan_applications` |
| **Collections** | `lib/features/collections/` | Due EMI queue, field collection logging, receipt issuance & settlement | `/collections` | `collections`, `receipts` |
| **Profile** | `lib/features/profile/` | Agent territory details, commission summary, session lock & sign-out | `/profile` | `users/{uid}` |

---

## 3. Admin Console (`admin/` — `in.speedmoney.admin`)

| Module | Path | Purpose & Key Responsibilities | Primary Routes | Key Collections / APIs |
| --- | --- | --- | --- | --- |
| **Core & Splash** | `lib/core/`, `lib/features/splash/` | AppConfig (`SpeedMoney Plus Admin`), Indigo Material 3 theme, Riverpod providers, GoRouter guards, animated splash | `/splash`, `/login`, `/lock` | `.env`, `FirebaseAuth` (admin claim) |
| **Portfolio Overview** | `lib/features/dashboard/` | Portfolio AUM, disbursement volume, overdue aging & approval metrics | `/dashboard` | `loan_applications`, `receipts` |
| **Underwriting & Loans** | `lib/features/applications/` | Application review queue, bio-data/KYC dossier inspection, return-engine field returns, approve/reject transitions, bank verification, payout/UTR confirmation | `/applications` | `loan_applications/{id}`, `POST /admin/loans/*` |
| **Users & Agents** | `lib/features/users/` | Customer KYC review, agent role provisioning, territory & limit management | `/users` | `users`, `POST /admin/users/*` |
| **Products & Settings** | `lib/features/settings/` | Loan product publishing (`loan_products`), tenure tiers, `app_config/lending` defaults, audit configuration | `/settings` | `loan_products`, `app_config/lending` |

---

## 4. Backend Gateway (`server/` — Node.js + Firebase Admin)

| Module | Purpose & Key Responsibilities | Key Endpoints / Jobs |
| --- | --- | --- |
| **Auth & Onboarding** | MSG91 OTP verification, custom token provisioning, email validation, password reset, onboarding step state machine | `POST /auth/*`, `POST /onboarding/*` |
| **Loan Lifecycle & Return Engine** | Server-managed `version` / `fieldStates` / `hasActiveReturns` updates, atomic transitions (`open` → `approved` / `rejected` → `disbursed`) | `POST /loans/*`, `POST /admin/loans/*` |
| **Document Upload & KYC Vault** | Signed/authenticated document upload (Aadhaar, PAN, live selfie, signature, asset doc) and private KYC number storage | `POST /documents/upload` |
| **KFS & OTP e-Sign** | Consent recording, OTP-backed agreement execution, SHA-256 hash & evidence ID, signed agreement PDF generation | `POST /esign/consent`, `POST /esign/verify-and-sign` |
| **Payments & Repayments** | Loan repayment summary, Razorpay UPI order creation, payment status verification/webhooks, receipt generation | `GET /loans/:id/summary`, `POST /razorpay/create-order`, `POST /razorpay/check-order-status` |
| **Notifications & Overdue Jobs** | FCM push notifications for stage transitions, approvals, payouts, and scheduled overdue EMI reminders | Cloud Functions / scheduled tasks |

---

## 5. App-Wise Feature & Implementation Status Matrix

> **Status Legend**: **Implemented** = Core flow & code in place | **Partial** = Foundation/helpers built, full flow pending | **Not Started** = Planned, placeholder or not yet built | **No need** = Not required for this app/role

| # | Feature / Module | Customer App | Agent App | Admin Console | Server (Node.js) |
| --- | --- | --- | --- | --- | --- |
| **1** | **Authentication & Onboarding** | **Implemented** (`auth/`, `onboarding/`, `security/` biometric lock) | **Not Started** (only `splash/` & `/login` placeholder) | **Implemented (Auth)** (`admin/auth/`; **No need** for onboarding) | **Implemented** (`auth/`, `admin/auth/`, `onboarding/` state machine & steps) |
| **2** | **Loan Lifecycle** (Apply, Bio-Data, KYC, Underwriting, Bank, e-Sign, Payout) | **Not Started** (`/loans` placeholder) | **Not Started** (`/leads` placeholder for assisted origination) | **Not Started** (`/applications` placeholder for underwriting & payout) | **Partial** (`lib/fsm.js`, `lib/versioned.js`; loan routes/repo pending) |
| **3** | **EMI Lifecycle** (Schedule, flat-rate/APR math, allocation, overdue) | **Not Started** (`/repayments` placeholder) | **Not Started** (`/collections` placeholder for field EMI collection) | **Not Started** (portfolio overdue & EMI tracking pending) | **Partial** (`finance/pricing.js`, `apr.js`, `schedule.js`, `allocation.js`, `jobs/`) |
| **4** | **Payment Integration** (Razorpay UPI order, intent, polling/webhooks) | **Not Started** | **Not Started** (field UPI/cash collection) | **No need** (Admin audits receipts/payouts; does not run customer checkout) | **Not Started** |
| **5a** | **Document Service — User-Uploaded Docs** (Aadhaar, PAN, live selfie, signature, asset/transfer proofs) | **Not Started** | **Not Started** (assisted KYC & collection proof upload) | **Not Started** (view/download dossier & upload disbursement proof) | **Not Started** |
| **5b** | **Document Service — System-Generated Docs** (KFS & OTP e-Sign Agreement PDF) | **Not Started** (KFS review, OTP e-sign, download PDF) | **No need** | **Not Started** (view/download signed agreement & KFS) | **Not Started** (consent, OTP e-sign, SHA-256 hash, PDF generation) |
| **6** | **Receipt Generation** (Monthly EMI payment receipts & PDFs) | **Not Started** (view & download monthly EMI PDF receipts) | **Not Started** (issue/share field collection receipt) | **Not Started** (audit & download payment/disbursal receipts) | **Not Started** (receipt record & PDF generation) |
| **7** | **Notification Service (FCM)** | **Not Started** | **Not Started** (lead & collection alerts) | **No need** (uses live Firestore queues) | **Partial** (`lib/notify.js` exists; loan/EMI FCM triggers pending) |
| **8** | **Profile Edit Requests** | **Partial** (`profile_repository.dart`; edit-request UI pending) | **No need** (managed by Admin) | **Not Started** (approve/reject customer edit requests) | **Implemented** (`profile/profile.routes.js`, `edit-requests/editRequest.service.js`, `profile.lock.policy.js`) |
| **9** | **Edge Cases** (Single-loan lock, idempotency, version concurrency, offline/retry, camera/biometric fallbacks, return-engine locks, session timeout) | **Partial** (`ApiClient` idempotency & `AppSessionNotifier` lock; loan/EMI/camera guards pending) | **Not Started** | **Not Started** | **Partial** (`lib/idempotency.js`, `versioned.js`, `ttl.js`, `rateLimiters.js`, `security/pii.js`; loan/payment guards pending) |

---

## 6. Related Design Documents

* [auth-onboarding-design-report.md](file:///C:/Users/gurun/Documents/PROJECTS/active/speedmoney/docs/auth-onboarding-design-report.md)
* [admin-auth-design.md](file:///C:/Users/gurun/Documents/PROJECTS/active/speedmoney/docs/admin-auth-design.md)
* [loan-lifecycle-design-report.md](file:///C:/Users/gurun/Documents/PROJECTS/active/speedmoney/docs/loan-lifecycle-design-report.md)
* [loan-server-action-plan.md](file:///C:/Users/gurun/Documents/PROJECTS/active/speedmoney/docs/loan-server-action-plan.md)
* [backend-implementation-plan.md](file:///C:/Users/gurun/Documents/PROJECTS/active/speedmoney/docs/backend-implementation-plan.md)
