# SpeedMoney — Admin Authentication: Data Schema & Implementation Plan

**Status:** Phase A-lite implemented (email + password login, sessions via Firebase token revocation, lockout, bootstrap CLI, admin app login/home). OTP second factor, invites, role management and password change from this design are NOT built yet.
**Written for:** you and the engineers who will implement it.
**Builds on:** [auth-onboarding-design-report.md](auth-onboarding-design-report.md), [backend-implementation-plan.md](backend-implementation-plan.md)

---

## 1. Where we are today

- `verifyAdminAuth` accepts any valid Firebase ID token whose `role` claim is `admin` (`server/src/middleware/auth.js`).
- Nothing creates an admin. There is no admin record, no credentials, no roles, no way to suspend one, and no audit of who an admin is. Tests make one with `setCustomUserClaims`.
- Customers and admins already differ by claim (`customer` vs `admin`), and customers authenticate by mobile OTP only.

## 2. Goals and non-goals

**Goals**
1. Admins live in their own collections, separate from `users`.
2. No public sign-up. Admins are created by a super admin (the first one by a CLI script).
3. Strong login: password **and** a second factor.
4. Role-based permissions, enforced on the server for every admin endpoint.
5. Instant revocation: suspending an admin or revoking a session takes effect on the next request, not after the token expires.
6. Every admin auth and management action is audited.

**Non-goals:** any UI; customer-side changes; email delivery (the server has no email provider — see open question 2).

## 3. Decisions (recommended defaults — see §11 for the ones you should confirm)

| # | Decision | Why |
|---|---|---|
| D1 | Admins are **separate Firestore collections** (`admins`, `admin_credentials`, …), never rows in `users` | Your requirement; also keeps customer queries, rules and retention untouched |
| D2 | Passwords are hashed **by the server** with `crypto.scrypt` (stdlib, no new dependency), stored in a server-only collection | Lets us enforce lockout, history and audit ourselves; Firebase email/password would share the customer user pool and offer less control |
| D3 | Firebase Auth is used only as the **token carrier**: the server mints a custom token after login; the admin app signs in with it | Reuses the existing token/ID-token flow and `verifyIdToken` |
| D4 | Second factor = **OTP to the admin's registered phone via MSG91** (the existing proof service) | Already built, tested live, no new dependency |
| D5 | One **role** per admin; role → permissions map lives in code, versioned | Simple, reviewable in a PR; add a roles collection only if roles must be edited at runtime |
| D6 | Admin Auth users get a prefixed uid (`adm_<random>`) and **no `phoneNumber`** on the Auth record | Prevents any clash with customers who share a phone number |
| D7 | Sessions are tracked server-side (`admin_sessions`) and checked on every request | Gives remote logout, absolute expiry and an audit trail |
| D8 | The first super admin is created by `npm run admin:create-super` using the service account | No default credentials, no open endpoint |

## 4. Data schema

All collections are **server-only**: Firestore rules deny every client read and write (the admin app talks to the API, like the customer app). Timestamps are Firestore `Timestamp`s.

> **Check before building:** the shared Firestore may already contain a legacy `admins/{uid}/inbox` from the earlier app. Confirm `admins` is empty in the target database. If it is not, use `admin_accounts` instead — the rest of this document is unchanged.

### 4.1 `admins/{adminId}` — the admin profile (no secrets)

```jsonc
{
  "adminId": "adm_8f3c…",            // = Firebase Auth uid
  "email": "asha@speedmoney.in",     // as entered
  "emailLower": "asha@speedmoney.in",// unique key (see admin_email_index)
  "name": "Asha Rao",
  "phone": "+919876543210",          // E.164; second-factor target
  "role": "underwriter",             // super_admin | admin | underwriter | support
  "status": "active",                // invited | active | suspended | disabled
  "mustChangePassword": false,       // true after invite / admin-initiated reset
  "phoneVerifiedAt": "<ts>",         // set at activation; login refuses without it
  "permissionsVersion": 1,           // bumped when role→permission map changes
  "createdBy": "adm_root…",          // adminId or "cli"
  "suspendedAt": null, "suspendedBy": null, "suspendReason": null,
  "lastLoginAt": "<ts>", "lastLoginIp": "203.0.113.7",
  "schemaVersion": 1,
  "createdAt": "<ts>", "updatedAt": "<ts>"
}
```

`disabled` = permanently removed (kept for audit); `suspended` = reversible.

### 4.2 `admin_credentials/{adminId}` — secrets, isolated on purpose

```jsonc
{
  "algo": "scrypt",
  "hash": "<base64>", "salt": "<base64>",
  "params": { "N": 32768, "r": 8, "p": 1, "keylen": 64 },   // stored so cost can be raised later
  "history": [ { "hash": "…", "salt": "…", "params": {…} } ], // last 5, blocks reuse
  "passwordChangedAt": "<ts>",
  "failedAttempts": 0,
  "lockedUntil": null,
  "lastFailedAt": null
}
```

Separate from `admins` so a listing or accidental read of profiles can never expose hashes.

### 4.3 `admin_email_index/{emailLower}`

`{ "adminId": "adm_…", "createdAt": "<ts>" }` — uniqueness, written in the same transaction as the profile (same pattern as `phone_index`).

### 4.4 `admin_invites/{inviteId}` — one-time activation

```jsonc
{
  "adminId": "adm_…", "tokenHash": "<sha256 of the token>",   // the token itself is never stored
  "role": "underwriter", "invitedBy": "adm_root…",
  "expiresAt": "<ts>",     // created + 72h; TTL field
  "consumedAt": null, "createdAt": "<ts>"
}
```

### 4.5 `admin_sessions/{sessionId}`

```jsonc
{
  "sessionId": "ses_…", "adminId": "adm_…",
  "createdAt": "<ts>", "lastSeenAt": "<ts>",   // lastSeenAt written at most every 5 min
  "expiresAt": "<ts>",                          // absolute limit, default 12h
  "ip": "203.0.113.7", "userAgent": "…",
  "revokedAt": null, "revokedBy": null, "revokeReason": null,
  "purgeAt": "<ts>"                             // set at expiry/revoke + 30d; TTL field
}
```

### 4.6 Reused existing collections

| Collection | How admins use it |
|---|---|
| `auth_proofs`, `otp_throttle` | Login / activation / reset OTP challenges. New `type` values: `admin_login`, `admin_activate`, `admin_reset`; `uid` = adminId. No code change to the proof service. |
| `audit_events` | Gains an optional `actor: { type: "admin" \| "customer" \| "system", id }` field. New event types in §7. |
| `admin_inbox` | Unchanged (shared queue for new profile-edit requests). |

### 4.7 Roles and permissions (in code)

```
super_admin  : admins:manage, admins:read, profile_edit:review, customers:read, audit:read
admin        : admins:read, profile_edit:review, customers:read
underwriter  : profile_edit:review, customers:read          (+ loans:* when loans exist)
support      : customers:read
```

Permission strings are checked with `requirePermission('profile_edit:review')`. This matrix is a **proposal** — see open question 3.

### 4.8 Indexes, TTL and rules (additions)

- **Composite indexes:** `admins` (`status` ↑, `createdAt` ↓), (`role` ↑, `createdAt` ↓); `admin_sessions` (`adminId` ↑, `createdAt` ↓); `admin_invites` (`adminId` ↑, `createdAt` ↓).
- **TTL fields:** `admin_invites.expiresAt`, `admin_sessions.purgeAt` (declared in `firestore.indexes.json` like the existing ones).
- **Index exemptions:** `admin_credentials.*` and `admin_sessions.userAgent` (never queried).
- **Rules:** nothing to add — the existing `match /{document=**}` deny covers all of these; add rules tests that prove it for each new collection.

## 5. Authentication flows

### 5.1 Login (password + phone OTP)

```
POST /api/admin/auth/login {email, password}
   → look up admin_email_index → admins + admin_credentials
   → if locked: 423 ACCOUNT_LOCKED (+retryAfterSec)
   → verify scrypt (constant time; a dummy hash is compared for unknown emails)
   → wrong/unknown: failedAttempts++ (lock after 5, 15 min) → 401 INVALID_CREDENTIALS (same for both)
   → correct but status ≠ active: 403 ACCOUNT_DISABLED
   → correct: reset counter, send OTP to admin.phone → 200 {challengeId, maskedPhone}

POST /api/admin/auth/verify-otp {challengeId, otp}
   → proof verified (5 attempts, 10 min) → create admin_sessions doc
   → custom token with claims { role: "admin", adminRole, sid, pwChange? }
   → 200 {customToken, sessionId, expiresAt, mustChangePassword}
   → app calls signInWithCustomToken, then sends the ID token as `Authorization: Bearer`

POST /api/admin/auth/resend-otp {challengeId}   (shares the 30s cooldown / 5 per hour)
```

### 5.2 Per-request check (`verifyAdminAuth`, rewritten)

1. `verifyIdToken(token, checkRevoked = true)` — rejects tokens revoked by suspension or password change.
2. Claim `role === "admin"`.
3. Load `admins/{uid}` (30-second in-memory cache): must be `active`.
4. Load `admin_sessions/{sid}` (same cache): not revoked, not past `expiresAt`.
5. Attach `req.admin = { adminId, role, permissions, sessionId }`; `requirePermission(...)` runs after.
6. If `mustChangePassword`: only `/me`, `/auth/change-password` and `/auth/logout` are allowed; everything else returns `403 PASSWORD_CHANGE_REQUIRED`.

Customer tokens stay unable to reach admin routes (claim differs) and the reverse.

### 5.3 Creating and activating an admin

```
POST /api/admin/admins {email, name, phone, role}       permission admins:manage
   → admins (status invited) + admin_email_index + admin_invites, one transaction
   → 201 {adminId, inviteToken}    ← token shown ONCE; super admin hands it over (open question 2)

POST /api/admin/auth/activate/start {inviteToken, newPassword}
   → validates token hash/expiry, password policy → stores credentials (not yet active)
   → sends OTP to the phone on file → {challengeId}
POST /api/admin/auth/activate/verify {challengeId, otp}
   → phoneVerifiedAt set, status → active, invite consumed, Auth user created (uid = adminId)
```

### 5.4 Password rules

- At least 12 characters; must not contain the email local part or the phone digits; must differ from the last 5 hashes.
- `change-password` requires the current password, then revokes **all other sessions** and refresh tokens.
- Forgot password (optional, phase A4): `forgot/start {email}` always answers 200; if the admin exists an OTP goes to their phone; `forgot/verify {challengeId, otp, newPassword}` sets it and revokes all sessions.

### 5.5 Bootstrap

`npm run admin:create-super -- --email … --name … --phone …` prompts for a password, writes `admins` + `admin_credentials` + `admin_email_index` as `active` with `phoneVerifiedAt` set. It refuses to run if a super admin already exists unless `--force` is passed.

## 6. API surface (all under `/api/admin`)

| Method | Path | Who | Purpose |
|---|---|---|---|
| POST | `/auth/login` | public | password step |
| POST | `/auth/verify-otp` | public | OTP step → custom token |
| POST | `/auth/resend-otp` | public | resend OTP |
| POST | `/auth/activate/start`, `/auth/activate/verify` | public (invite token) | first-time setup |
| POST | `/auth/forgot/start`, `/auth/forgot/verify` | public | self-service reset (A4) |
| POST | `/auth/logout` | admin | revoke current session |
| POST | `/auth/change-password` | admin | change own password |
| GET | `/me` | admin | profile, role, permissions |
| GET | `/auth/sessions` | admin | list own sessions |
| DELETE | `/auth/sessions/:sid` | admin | revoke one of own sessions |
| GET | `/admins`, `/admins/:id` | `admins:read` | list / read admins |
| POST | `/admins` | `admins:manage` | create + invite |
| PATCH | `/admins/:id` | `admins:manage` | name, phone, role |
| POST | `/admins/:id/suspend`, `/reinstate` | `admins:manage` | status |
| POST | `/admins/:id/reset-password` | `admins:manage` | new invite, `mustChangePassword`, sessions revoked |
| POST | `/admins/:id/revoke-sessions` | `admins:manage` | force logout |

Existing profile-edit endpoints keep their paths and gain `requirePermission('profile_edit:review')`.

**Guards on management actions:** an admin cannot suspend, demote or disable themselves; the last active `super_admin` can never be suspended, demoted or disabled.

## 7. Security controls

- **Rate limits:** login 10 / 15 min per IP; OTP endpoints reuse `otpStartLimiter` / `otpVerifyLimiter`; per-account lockout (5 failures → 15 min, doubling on repeat).
- **No enumeration:** unknown email and wrong password are indistinguishable by message and by time; forgot-password always answers 200.
- **Suspension is immediate:** `updateUser({disabled: true})` + `revokeRefreshTokens` + session `revokedAt`.
- **Secrets:** hashes only in `admin_credentials`; invite tokens stored as SHA-256; nothing sensitive in logs or audit `meta` (field names only).
- **CORS:** admin web origins go in `CORS_ORIGINS` for production (the localhost rule already covers development).
- **Audit events:** `admin_login_succeeded`, `admin_login_failed`, `admin_locked`, `admin_logout`, `admin_created`, `admin_activated`, `admin_role_changed`, `admin_suspended`, `admin_reinstated`, `admin_password_changed`, `admin_password_reset`, `admin_sessions_revoked`. Each carries `actor` and the target `adminId`; IP is recorded for login events only.
- **Dev bypass:** the existing `ALLOW_DEV_OTP_BYPASS` (never honoured in production) also applies to the admin OTP, so local testing needs no SMS.

## 8. Implementation plan

Each phase ends with unit tests and the emulator E2E extended; nothing merges without `npm run test:emu` green.

| Phase | Delivers | Main files |
|---|---|---|
| **A0 Foundations** | Admin env/config (lockout, session length, invite TTL); scrypt `passwordHasher` + password policy; role→permission map + `requirePermission`; `audit()` gains `actor` | `lib/passwordHasher.js`, `admin/rbac.js`, `lib/audit.js`, `config/index.js` |
| **A1 Data + bootstrap** | Admin repository (profile + credentials + email index in one transaction); indexes / TTL / exemptions; rules tests for the new collections; `admin:create-super` CLI | `admin/admin.repository.js`, `scripts/create-super-admin.js`, `firestore.indexes.json` |
| **A2 Login + sessions** | `login`, `verify-otp`, `resend-otp`, `logout`, `/me`; lockout; session create/check; rewritten `verifyAdminAuth`; existing admin routes get permissions | `admin/auth/*`, `middleware/auth.js` |
| **A3 Admin management** | create + invite, activate (start/verify), list/get/update, suspend/reinstate, role change, reset-password, revoke-sessions, last-super-admin and self-action guards | `admin/admins/*` |
| **A4 Password lifecycle** | change-password (revokes other sessions), `mustChangePassword` gating, history check, optional forgot-password | `admin/auth/password.*` |
| **A5 Hardening** | Own-session list/revoke, cache invalidation on suspend/role change, session-purge TTL, docs + work log, review pass | — |

**Tests to write (emulator E2E):** happy-path login with OTP; wrong password ×5 → locked → unlocks; unknown email same response as wrong password; suspended admin gets 401 on the very next request; revoked session rejected; permission matrix (each role vs each endpoint → 200/403); a customer token on admin routes and an admin token on customer routes → 403; invite activation incl. expired/reused token; last-super-admin and self-demotion refused; password history; `mustChangePassword` gating; credentials never appear in any API response; rules tests deny every new collection.

## 9. Migration of today's admins

Any admin currently created with a bare `role: admin` claim will be **rejected** after A2 (no `admins` doc). Run `admin:create-super` first, then create the rest through the API. The test helpers that call `setCustomUserClaims` are updated in A2 to create an `admins` doc and session.

## 10. Risks

| Risk | Mitigation |
|---|---|
| We own password security | scrypt with stored parameters, lockout, history, length ≥ 12, review by `ecc:security-reviewer` before release |
| SMS second factor is weaker than an authenticator app | Acceptable for v1 (SIM-swap risk noted); `mfa.method` is a field-level extension point for TOTP later |
| Per-request session + admin lookups add latency | 30-second cache; admin traffic is low |
| `admins` name may collide with legacy data | Check before A1 (§4 note) |

## 11. Open questions — please confirm

1. **Second factor:** phone OTP via MSG91 (assumed), or an authenticator app (TOTP)? TOTP needs one small dependency and an enrolment step.
2. **Invite delivery:** there is no email provider, so the invite token is shown once to the super admin to hand over. Is that acceptable, or should we add an email provider first?
3. **Roles:** are `super_admin`, `admin`, `underwriter` and `support` right, and does the permission matrix in §4.7 match who should approve profile edits?
4. **Self-service forgot password:** allow it (OTP to the registered phone), or only a super admin can reset?
5. **Session length:** 12 hours absolute, no idle timeout (assumed). Shorter?
6. **Separate Firebase project for admins?** Assumed no — same project, separated by claim and uid prefix.
