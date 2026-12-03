# SpeedMoney — Auth & Account Onboarding: Full End-to-End Design Report

**Version:** 2.0 (Final — decisions locked)  
**Date:** 2026-12-01  
**Scope:** Auth + Account Onboarding (identity → profile → device binding) + Profile Edit Lock with admin-granted, time-boxed, field-scoped access  
**Stack:** Flutter (UI only — no business logic) · Node.js/Express (all logic) · Firebase (Auth + Firestore) · Cloudinary (object storage)  
**Status:** All 13 decisions locked. Ready for implementation.

---

## Table of Contents

1. Executive Summary
2. Principles (SOLID)
3. Screen Flow
4. Onboarding State Machine
5. Firestore Schema
6. Backend Design
7. Profile Edit Lock (full flow)
8. Google Play Native APIs
9. Flutter Structure & Responsibility Boundary
10. Device Info Capture
11. Firestore Rules
12. Audit, Notifications, Retention
13. Locked Decisions
14. What This Design Guarantees
15. PRD-Ready Artifacts (to be generated next)

---

## 1. Executive Summary

This report consolidates the complete design for SpeedMoney's **auth and account onboarding**, plus the **profile edit lock** with admin-approved, time-boxed, field-scoped edit grants. It defines:

- The onboarding **state machine** (server-authoritative, atomic).
- The **Firestore schema** (top-level, uid-keyed collections).
- The **Node.js API surface** and SOLID code structure.
- The **Flutter** UI/state structure with Google Play native hint pop-ups — Flutter is **view + input + device capability + state mirror only**; all logic lives in the backend.
- **Device info capture** on every session (PII-free event log).
- The **profile edit request → admin grant** flow, with mandatory reason and mandatory reason category.
- **Firestore rules**, audit, notifications, and retention.

Out of scope: KYC, loan application, disbursement, repayment (handled in the existing loan lifecycle per the PRD).

---

## 2. Principles (SOLID, applied)

| Principle | Application |
|---|---|
| **S**ingle Responsibility | One screen = one concern; one endpoint = one use case; `AuthService`, `ProfileService`, `DeviceService`, `OnboardingOrchestrator`, `ProfileWriteGuard` are separate. |
| **O**pen/Closed | Onboarding steps are registered `OnboardingStep` handlers; adding a step = add a handler, not edit a god-function. |
| **L**iskov | `ProofVerifier` (`Msg91Verifier`, `EmailVerifier`) and `DeviceHintProvider` (`Android`, `Ios`, `Noop`) are interchangeable. |
| **I**nterface Segregation | Flutter repositories per domain (`AuthRepository`, `ProfileRepository`, `DeviceRepository`, `EditRequestRepository`). Backend: thin controllers, capability services. |
| **D**ependency Inversion | Controllers depend on interfaces (`IAuthService`, `IProfileWriteGuard`, `IEditRequestRepo`), not concrete Firestore/MSG91 clients — enables emulator tests. |

**Flutter state management:** Riverpod, with a single `OnboardingNotifier` mirroring the server FSM.

---

## 3. Screen Flow (as specified)

```
1. Mobile auth        (+ Google Play Phone Number Hint pop-up)
2. Email auth         (+ Google Play email hint / Credential Manager pop-up)
3. First name, last name, DOB
4. Gender, address
5. Biometric protection (shown, skippable, records biometricDecided)
```

Native hint pop-ups are **advisory UX only** — they pre-fill fields; OTP verification remains mandatory for both phone and email.

---

## 4. Onboarding State Machine

### 4.1 States

```
notStarted → mobileVerified → emailVerified → profileCompleted
           → addressCompleted → biometricDecided → completed
```

`abandoned` is a terminal side-state (7-day TTL-driven).

### 4.2 Transitions (server-enforced, ordered, non-skippable)

| From | Event | To | Guard |
|---|---|---|---|
| `notStarted` | `mobile.verified(phoneProof)` | `mobileVerified` | valid proof; phone unused |
| `mobileVerified` | `email.verified(emailProof)` | `emailVerified` | valid proof; email unused |
| `emailVerified` | `profile.submitted(firstName,lastName,dob,gender)` | `profileCompleted` | schema valid |
| `profileCompleted` | `address.submitted(address)` | `addressCompleted` | schema valid |
| `addressCompleted` | `biometric.decided(bool)` | `biometricDecided` | — |
| `biometricDecided` | `finalize()` | `completed` | all prior steps satisfied; **atomic txn** |
| any | `abandon()` (7-day TTL) | `abandoned` | — |

**Rules:**
- Out-of-order call → `409 ONBOARDING_OUT_OF_ORDER`.
- Each transition is idempotent (`Idempotency-Key` header → `idempotency/{key}`).
- `finalize()` runs in **one Firestore transaction**.
- Client never writes `onboarding_sessions`; backend only.
- **Firebase user is created at `mobileVerified`** (uid exists from step 1); abandoned sessions cleaned by 7-day TTL.

---

## 5. Firestore Schema (top-level collections)

```
users/{uid}                                  ← account profile (durable result)
onboarding_sessions/{uid}                    ← FSM state (transient process)
device_bindings/{uid}/devices/{deviceId}     ← device + FCM + lastSeen (security)
device_events/{uid}/{eventId}                ← PII-free security event log
profile_edit_requests/{requestId}            ← edit requests + grants
auth_proofs/{proofId}                        ← short-lived OTP proof tokens (TTL)
phone_index/{phone}, email_index/{email}     ← uniqueness (backend-only)
idempotency/{key}                            ← replay guard
audit_events/{eventId}                       ← immutable audit trail
```

**Storage principle:** device info and onboarding sessions are **top-level, uid-keyed** — not subcollections of `users/{uid}`. Rationale: write-ownership separation, divergent retention, cleaner rules, no heartbeat contention on the profile doc, blast-radius containment, and consistency with existing PRD patterns (`loan_locks/{uid}`, `admins/{uid}/inbox`).

### 5.1 `users/{uid}`

```jsonc
{
  "uid": "...",
  "role": "customer",                  // custom claim authoritative; mirrored for queries
  "accountStatus": "pending_kyc",      // backend-only
  "phone": "+91XXXXXXXXXX",
  "email": "a@b.com",
  "firstName": "…", "lastName": "…",
  "dob": "1995-04-12",
  "gender": "male|female|other|prefer_not_to_say",
  "address": {
    "line1": "...", "line2": "...", "city": "...",
    "state": "...", "pincode": "6-digit", "country": "IN"
  },
  "biometricEnabled": true,
  "onboardingCompletedAt": "<ts>",
  "schemaVersion": 1,
  "createdAt": "<ts>", "updatedAt": "<ts>"
}
```

**Write ownership:** backend-only for all onboarding writes. Owner reads. `phone`, `email`, `accountStatus`, `role`, `onboardingCompletedAt` are never owner-writable.

### 5.2 `onboarding_sessions/{uid}`

```jsonc
{
  "uid": "abc123",
  "state": "emailVerified",
  "version": 3,                       // optimistic concurrency
  "phoneProofId": "prf_01", "emailProofId": "prf_02",
  "phone": "+91XXXXXXXXXX", "email": "a@b.com",
  "steps": {
    "mobile":    { "completedAt": "<ts>" },
    "email":     { "completedAt": "<ts>" },
    "profile":   { "completedAt": "<ts>" },
    "address":   { "completedAt": "<ts>" },
    "biometric": { "completedAt": "<ts>", "enabled": true }
  },
  "createdAt": "<ts>", "updatedAt": "<ts>",
  "completedAt": null, "abandonedAt": null,
  "expiresAt": "<ts>"                 // created + 7d (abandon TTL)
}
```

Holds **state + timestamps + proof references only** — no proof secrets, no device info, no PII beyond phone/email. Profile data lives in `users/{uid}`; history lives in `audit_events`. Purged after `completed` + retention window; abandoned sessions purged at `expiresAt` (7 days).

### 5.3 `device_bindings/{uid}/devices/{deviceId}`

```jsonc
{
  "deviceId": "<stable id>",          // Android: ANDROID_ID + server fallback; iOS: IDFV
  "platform": "android|ios",
  "model": "Pixel 8", "osVersion": "14", "appVersion": "1.4.2",
  "fcmToken": "…",
  "firstSeenAt": "<ts>", "lastSeenAt": "<ts>",
  "biometricCapable": true, "biometricEnabledOnDevice": true,
  "riskFlags": []                     // e.g. ["emulator","rooted"]
}
```

**Device info captured every session:** upsert on login/app-open/finalize.

### 5.4 `device_events/{uid}/{eventId}` — PII-free security log

```jsonc
{
  "event": "login|app_open|finalize|edit_request",
  "deviceId": "abc",
  "platform": "android",
  "model": "Pixel 8",
  "osVersion": "14",
  "appVersion": "1.4.2",
  "at": "<ts>"
}
```

**Rule: no phone, no email, no name, no address, no PII in this collection.** Only technical facts. Why: this log is read by security/ops tooling and may be exported to monitoring systems; keeping it PII-free avoids leaking personal data outside the tightly-controlled `users`/`profile_edit_requests` collections.

### 5.5 `profile_edit_requests/{requestId}`

```jsonc
{
  "requestId": "per_01",
  "uid": "abc123",
  "requestedFields": ["address", "dob"],
  "reason": "DOB entered incorrectly at onboarding — correct DOB is 1995-04-12",   // REQUIRED
  "reasonCategory": "dob_correction",   // REQUIRED (enum)
  "status": "pending",                  // pending | approved | rejected | expired | cancelled
  "decidedBy": null, "decidedAt": null,
  "decisionNote": null,                 // REQUIRED on reject; optional on approve
  "accessGrantedUntil": null,           // <ts>; only when approved; ≤ now + 72h
  "createdAt": "<ts>", "updatedAt": "<ts>",
  "expiresAt": "<ts>",                  // created + 30d (stale-pending TTL)
  "schemaVersion": 1
}
```

**Editable field allow-list (via grant):** `firstName`, `lastName`, `dob`, `gender`, `address` (biodata included — decision #8).  
**Never editable here:** `phone`, `email`, `accountStatus`, `role`, `onboardingCompletedAt`, `biometricEnabled`.

### 5.6 `auth_proofs/{proofId}`

```jsonc
{
  "type": "phone|email",
  "subject": "+91… | a@b.com",
  "issuedAt": "<ts>", "expiresAt": "<ts>",   // TTL 10 min
  "consumed": false,
  "nonce": "..."
}
```

`phoneProof`/`emailProof` are **opaque proofIds** (not JWTs) — server looks up, checks TTL + not-consumed, consumes atomically. Simpler to revoke.

---

## 6. Backend Design (Node.js — all logic)

### 6.1 API surface

| Method | Path | Actor | Purpose |
|---|---|---|---|
| POST | `/api/auth/phone/start` | public | send OTP (MSG91) |
| POST | `/api/auth/phone/verify` | public | verify OTP → `phoneProof` |
| POST | `/api/auth/email/start` | public | send email OTP |
| POST | `/api/auth/email/verify` | public | verify → `emailProof` |
| POST | `/api/auth/register` | `phoneProof` | create Firebase user + `users/{uid}` + `onboarding_sessions/{uid}` (txn) — **at mobileVerified** |
| POST | `/api/onboarding/mobile` | customer | consume `phoneProof` → `mobileVerified` |
| POST | `/api/onboarding/email` | customer | consume `emailProof` → `emailVerified` |
| POST | `/api/onboarding/profile` | customer | first/last name + dob + gender → `profileCompleted` |
| POST | `/api/onboarding/address` | customer | address → `addressCompleted` |
| POST | `/api/onboarding/biometric` | customer | decision → `biometricDecided` |
| POST | `/api/onboarding/finalize` | customer | **atomic completion** |
| GET | `/api/onboarding/state` | customer | read FSM (resume) |
| POST | `/api/devices/heartbeat` | customer | upsert device + `lastSeenAt` + PII-free event |
| GET | `/api/profile` | customer | read profile + lock status + active grant |
| POST | `/api/profile/edit-requests` | customer | create request (fields + reason + reasonCategory) |
| GET | `/api/profile/edit-requests` | customer | list own requests |
| POST | `/api/profile/edit-requests/:id/cancel` | customer | cancel **pending only** |
| PATCH | `/api/profile` | customer | edit — guard: active grant, field-scoped |
| GET | `/api/admin/profile-edit-requests` | admin | list (filter by status/category) |
| POST | `/api/admin/profile-edit-requests/:id/approve` | admin | `{ accessGrantedUntil (≤72h), decisionNote? }` |
| POST | `/api/admin/profile-edit-requests/:id/reject` | admin | `{ decisionNote }` — **required** |

**Auth:** `verifyCustomerAuth` on all customer endpoints; `verifyAdminAuth` + `adminLimiter` (60 req/15m) on admin endpoints. Reuse existing rate limiters (`phoneStatusLimiter`, `otpVerifyLimiter`, `accountActionLimiter`, `loginLimiter`); add `onboardingStepLimiter`.

**Idempotency:** every POST accepts `Idempotency-Key`.

### 6.2 Code structure

```
backend/src/onboarding/
  onboarding.routes.js  onboarding.controller.js
  onboarding.orchestrator.js         // ordered steps, guards, txn
  onboarding.stateMachine.js         // single source of truth for states/transitions
  onboarding.repository.js           // IOnboardingRepo
  steps/ mobile.step.js email.step.js profile.step.js address.step.js biometric.step.js finalize.step.js
  proofs/ proof.service.js msg91.proofVerifier.js email.proofVerifier.js
  devices/ device.service.js device.repository.js deviceEvent.repository.js

backend/src/profile/
  profile.routes.js  profile.controller.js  profile.service.js
  profile.write.guard.js             // ProfileWriteGuard
  profile.lock.policy.js             // editable field allow-list
  profile.schemas.js                 // zod
  edit-requests/ editRequest.service.js editRequest.repository.js grant.resolver.js
```

**Key interfaces:**
```js
class IProofVerifier { async issue(subject, channel) {} async consume(proofId) {} }
class IOnboardingStep { get state() {} get requires() {} async apply(ctx, payload) {} }
class IOnboardingRepo { async get(uid) {} async transition(uid, event, mutator) {} }
class IEditRequestRepo { async create(){} async get(){} async listByUid(){} async transition(){} async activeGrantFor(uid){} }
class IProfileWriteGuard { async assertCanEdit(uid, fields){} }
```

Each step's `apply()` runs **inside** `transition()`'s Firestore transaction — steps cannot write outside a txn.

### 6.3 Atomicity

| Operation | Transaction contents |
|---|---|
| **register** | create Firebase user; write `users/{uid}`, `onboarding_sessions/{uid}`, `phone_index`, `email_index` |
| **each step** | guard read + `onboarding_sessions/{uid}` update (`version++`) + `audit_events` append |
| **finalize** | `users/{uid}` (profile + `accountStatus: pending_kyc` + `onboardingCompletedAt`); `onboarding_sessions/{uid}` → `completed`; upsert `device_bindings`; append `device_events` (PII-free); append `audit_events` |
| **approve grant** | `profile_edit_requests` → approved (`decidedBy/At/accessGrantedUntil`); supersede prior active grant; `audit_events`; enqueue notification |
| **profile edit** | guard read (grant + user); field-diff write `users/{uid}`; `audit_events`; `device_events` append |

---

## 7. Profile Edit Lock — Full Flow

### 7.1 Concept

- `users/{uid}` profile fields are **locked** once onboarding completes.
- Customer cannot edit directly. They raise an **edit request** → `profile_edit_requests/{requestId}`.
- Admin reviews → **approves with a time window** (`accessGrantedUntil` ≤ now + 72h) → customer gets a temporary, field-scoped write grant.
- After the window, profile re-locks automatically. A **scheduled function** flips stale grants to `expired`.
- **Reason and reasonCategory are mandatory** on every request.

### 7.2 Request FSM (updated per decisions #10, #12, #13)

```
pending ──approve──▶ approved ──(window passes)──▶ expired
   ├──reject──▶ rejected
   └──cancel (customer)──▶ cancelled
pending ──(30d TTL)──▶ expired
```

- **No `used` state** (decision #10: request stays `approved` for the whole window; multiple edits allowed until `accessGrantedUntil`).
- One active grant per user; new grant supersedes old.
- Customer can cancel **pending only** (decision #12).
- **3-day cooldown after rejection** (decision #13); one pending at a time.
- Scheduled function (every 15 min) expires grants where `accessGrantedUntil < now`; TTL purges stale `pending` after 30 days.

### 7.3 Enforcement — `ProfileWriteGuard`

Firestore rules keep `users/{uid}` backend-write-only (rules cannot query other collections to validate a grant → backend is authoritative). Before every write:

```
canEdit(uid, requestedFields):
  user = get users/{uid}
  if user.onboardingCompletedAt == null: allow        // still onboarding
  grant = latest approved, non-expired grant for uid
  if grant == null or now > grant.accessGrantedUntil: reject 403 PROFILE_LOCKED
  if requestedFields ⊄ grant.requestedFields: reject 403 FIELD_NOT_GRANTED
  allow
```

### 7.4 Reason — mandatory validation

- `reason`: **required**, trimmed, **10–300 chars**, no URLs/HTML. Reject → `400 REASON_REQUIRED` / `REASON_TOO_SHORT` / `REASON_INVALID`.
- `reasonCategory`: **required** enum (`relocation | name_correction | dob_correction | contact_change | marriage | documentation | other`) — decision #8 makes this mandatory for identity-sensitive fields.
- **`decisionNote` is required on reject** (`400 DECISION_NOTE_REQUIRED`) — symmetry with customer's reason.
- Audit stores `reasonHash` (PII-light immutable log); full text lives in the request doc (admin + owner scoped). Requests retained for compliance; stale pending → `expired` at 30d, purge after 90d (configurable).

### 7.5 Grant window

- Admin chooses `accessGrantedUntil`; server enforces **≤ now + 72h**.
- After expiry, scheduled function flips `approved → expired`; profile re-locks.

---

## 8. Google Play Native APIs

| Field | API | Plugin boundary |
|---|---|---|
| Mobile number | Play Services **Phone Number Hint** (`Identity.getPhoneNumberHintIntent`) | `AndroidDeviceHintProvider` |
| Email | **Credential Manager** / Google Sign-In email hint | `AndroidDeviceHintProvider` |

- Interface `DeviceHintProvider` with `AndroidDeviceHintProvider`, `IosDeviceHintProvider` (no phone hint → empty), `NoopDeviceHintProvider` (tests).
- Pop-ups **pre-fill only**; **OTP verification always mandatory** (decision #1). Play Services unavailable → manual entry fallback (no dead-end).

---

## 9. Flutter Structure & Responsibility Boundary

### 9.1 Structure

```
lib/features/onboarding/
  domain/ onboarding_state.dart onboarding_notifier.dart onboarding_step.dart
  data/ onboarding_repository.dart auth_repository.dart device_repository.dart
  presentation/ mobile_auth_screen.dart email_auth_screen.dart profile_screen.dart
                address_screen.dart biometric_screen.dart
  di/ onboarding_providers.dart
  device/ device_hint_provider.dart android_device_hint_provider.dart
          ios_device_hint_provider.dart noop_device_hint_provider.dart device_info_collector.dart

lib/features/profile/
  data/ profile_repository.dart edit_request_repository.dart
  domain/ profile_notifier.dart
  presentation/ profile_screen.dart edit_request_screen.dart edit_profile_screen.dart
```

### 9.2 Responsibility Boundary (locked)

**Flutter is view + input + device capability + state mirror only. No business logic.**

| Flutter SHOULD do | Flutter MUST NOT do |
|---|---|
| Render UI, forms, state-driven views | Decide onboarding state transitions |
| Collect input, Play Services hints | Enforce profile edit lock / grant |
| Client-side input validation (UX only) | Validate uniqueness of phone/email |
| Local device capability (`local_auth`, Play Services, device info, FCM) | Compute OTP proof / trust |
| State mirroring (Riverpod) | Write Firestore directly (rules: `allow write: if false`) |
| Secure storage of ID token | Decide editable fields, cooldowns, rate limits |
| Navigation from server state | Any financial/KYC logic (later) |

**Rule of thumb:** *Flutter may predict the outcome for UX; the backend decides the outcome for truth.* On disagreement, the server wins; the client re-syncs via `GET /onboarding/state` or `GET /api/profile` and handles `403 PROFILE_LOCKED` / `409 ONBOARDING_OUT_OF_ORDER` gracefully.

**Practical implication:** Flutter is a thin client; every action = one API call; response carries new state; client renders it. Client-side validation only reduces round-trips — never the security boundary.

---

## 10. Device Info Capture

- **Device ID:** Android `ANDROID_ID` + server fallback; iOS IDFV (decision #6).
- **Captured every session:** upsert `device_bindings/{uid}/devices/{deviceId}` on login/app-open/finalize; bump `lastSeenAt`.
- **PII-free event log:** append `device_events/{uid}/{eventId}` with technical facts only (event, deviceId, platform, model, osVersion, appVersion, at) — **no phone, email, name, address** (decision #7).
- **FCM token:** registered here on `finalize` and refreshed via heartbeat.
- **Risk flags:** e.g. `emulator`, `rooted` recorded in `device_bindings`.

---

## 11. Firestore Rules (sketch)

```js
match /users/{uid} {
  allow read: if request.auth.uid == uid;
  allow write: if false;                       // backend only
}
match /onboarding_sessions/{uid} {
  allow read: if request.auth.uid == uid;      // resume
  allow write: if false;
}
match /device_bindings/{uid}/devices/{deviceId} {
  allow read: if request.auth.uid == uid;
  allow write: if false;                       // heartbeat via API
}
match /device_events/{uid}/{eventId} {
  allow read, write: if false;                 // backend/ops only
}
match /profile_edit_requests/{requestId} {
  allow read: if request.auth.uid == resource.data.uid;
  allow write: if false;
}
match /auth_proofs/{proofId} { allow read, write: if false; }   // server-only
match /phone_index/{p}, /email_index/{e} { allow read, write: if false; }
```

Admin access via Admin SDK (bypasses rules), consistent with existing admin routes.

---

## 12. Audit, Notifications, Retention

- **Audit (`audit_events`):** every transition — `onboarding_step_completed`, `onboarding_finalized`, `profile_edit_requested` (with `reasonHash`), `profile_edit_approved`/`rejected` (with `decisionNoteHash`), `profile_edited` (field diff). Immutable.
- **Notifications:** customer notified on grant approve/reject/expiry via `users/{uid}/notifications`; admin notified on new request via `admins/{uid}/inbox` using the **already-planned `onProfileRequestWritten` Firestore trigger**. Push payloads PII-free; full text in-app via deep link.
- **Retention:** `onboarding_sessions` purged after `completed` + retention; abandoned at `expiresAt` (7d). `profile_edit_requests` retained for compliance; stale pending → `expired` at 30d; purge after 90d. `device_bindings` retained for security/audit. `device_events` retained per security policy (PII-free, so lower risk).

---

## 13. Locked Decisions (all 13)

| # | Decision | Locked value |
|---|---|---|
| 1 | Email trust | **Always OTP** (Google email pop-up = pre-fill only) |
| 2 | Profile writes | **Backend-only** (rules `allow write: if false`) |
| 3 | `register` timing | **At `mobileVerified`** (uid created then; 7-day TTL cleans abandoned) |
| 4 | Abandon TTL | **7 days** (soft-delete) |
| 5 | Biometric step | **Shown, skippable, records `biometricDecided`** either way |
| 6 | Device ID | **Android `ANDROID_ID` + server fallback; iOS IDFV** |
| 7 | `device_events` | **PII-free** — technical facts only; no phone/email/name/address |
| 8 | Identity fields editable | **Yes — biodata (first/last name, DOB) editable via grant**; `reasonCategory` mandatory |
| 9 | Grant window | **Admin-chosen, capped < 72 hours** (server-enforced) |
| 10 | `used` marking | **Until window expiry** — request stays `approved` through window; no `used` state |
| 11 | One active grant per user | **Yes** |
| 12 | Customer cancel | **Yes — pending only, not approved** |
| 13 | Re-request cooldown | **3 days** after rejection |

**Editable field allow-list (grant):** `{ firstName, lastName, dob, gender, address }`.  
**Never editable via this flow:** `phone`, `email`, `accountStatus`, `role`, `onboardingCompletedAt`, `biometricEnabled`.

---

## 14. What This Design Guarantees

- **Atomic finalize** — single transaction; no half-complete accounts.
- **Server-authoritative FSM** — no step skipping/reordering; idempotent per step.
- **Native hints are convenience, not trust** — OTP always mandatory.
- **Device info every session** — `device_bindings` upsert + PII-free `device_events`.
- **Profile locked** — backend-only writes + field-scoped, time-boxed grant (≤72h); reason + reasonCategory mandatory; reject requires `decisionNote`; full audit.
- **SOLID & testable** — pluggable steps/verifiers/hint providers; emulator-testable without MSG91/Play Services.
- **Thin Flutter client** — view + input + device capability + state mirror only; all logic in backend; replaceable UI.
- **Versioned schema** — `schemaVersion` + `onboarding_sessions.version` for future migrations.
- **Top-level collections** — clean rules, divergent retention, no profile-doc contention.
- **Full audit trail** — immutable, PII-light (hashes), with `onProfileRequestWritten` trigger integration.

---

## 15. PRD-Ready Artifacts (to be generated next, on confirmation)

1. Full onboarding **state diagrams** (Mermaid).
2. Exact request/response **payload schemas** (zod + JSON examples) for all endpoints.
3. Complete **Firestore rules** for onboarding + profile edit + device collections.
4. **Flutter notifier pseudocode** (Riverpod) for onboarding + profile edit.
5. **`onProfileRequestWritten`** Cloud Function trigger spec (admin inbox + customer notification).
6. **Scheduled functions** spec: grant expiry (15 min), abandon TTL (daily), stale-pending TTL (daily).
7. **Test plan** mapping to the existing 273-test backend suite + emulator E2E.

---

**End of Report v2.0.** All decisions locked. Confirm to proceed to the PRD-ready artifacts in §15.
