# Backend Implementation Plan

Source: [auth-onboarding-design-report.md](auth-onboarding-design-report.md). Code lives in `server/`.

## Done (Phase 0 — scaffold)
- Express 5 app (`src/app.js`) + entry (`src/server.js`), helmet, CORS allow-list, JSON body limit, graceful shutdown.
- Zod-validated env config (`src/config`) incl. locked policy values (7d abandon, 10m proof TTL, 72h grant cap, 3d cooldown, 30d stale).
- Lazy Firebase Admin init (`src/config/firebase.js`).
- `verifyCustomerAuth` / `verifyAdminAuth` (ID token + `role` claim), rate limiters, error handler (`AppError`, Zod → 400).
- Every endpoint from report §6.1 routed; unimplemented ones return `501 NOT_IMPLEMENTED`.
- Smoke test (`npm test`).

## Phases

| # | Phase | Delivers | Report § |
|---|---|---|---|
| 1 | Foundations | Idempotency middleware (`idempotency/{key}`), `audit_events` writer, Firestore repo base w/ txn helper, jest-free test harness on Firestore emulator | 4.2, 6.3, 12 |
| 2 | Proofs & auth | `auth_proofs` service (opaque id, 10m TTL, atomic consume), `IProofVerifier` + MSG91 / email OTP verifiers, `/api/auth/*` | 5.6, 6.1 |
| 3 | Onboarding FSM | `onboarding.stateMachine.js`, orchestrator, repo `transition()` (txn + `version++` + audit), step handlers, `register` (Firebase user + users + session + phone/email index), `GET /state`, 409 out-of-order | 4, 6.2 |
| 4 | Finalize + devices | Atomic `finalize` (`pending_kyc`, `onboardingCompletedAt`), `device_bindings` upsert, PII-free `device_events`, `/devices/heartbeat` | 6.3, 10 |
| 5 | Profile read + lock | `GET /api/profile` (lock status + active grant), `ProfileWriteGuard`, `profile.lock.policy` allow-list, `PATCH /api/profile` (field diff + audit) | 7.3 |
| 6 | Edit requests | Create/list/cancel (customer), approve/reject (admin), mandatory reason/category/decisionNote, 72h cap, one-active-grant, 3d reject cooldown, one pending at a time | 7 |
| 7 | Scheduled jobs & triggers | Grant expiry (15 min), abandon TTL (daily), stale-pending TTL (daily), `onProfileRequestWritten` notifications | 7.2, 12 |
| 8 | Rules & hardening | `firestore.rules` + rules tests, indexes (`profile_edit_requests` on `uid`+`createdAt`), emulator E2E | 11 |

## Status: Phases 1–8 implemented and tested on the local Firebase emulators (38 tests)
- Phases 1–4: MSG91 widget client, proofs, register/login, FSM + orchestrator + steps, idempotency, audit, devices.
- Phase 5–6: `ProfileWriteGuard` rules (`profile.lock.policy.js`), `GET/PATCH /api/profile`, customer + admin edit-request endpoints.
- Phase 7: `src/jobs` — `expireGrants` (15 min), `expireStalePending` (daily), `abandonSessions` (daily). Off unless `ENABLE_JOBS=true`.
- Phase 8: `firestore.rules`, `firestore.indexes.json`, `firebase.json` (emulators), rules tests.
- Tests: `npm test` (unit, no emulator) · `npm run test:emu` (unit + HTTP end-to-end + rules, on the emulators; needs Java + firebase CLI).
- Also done: OTP resend (`POST /api/auth/phone/resend`, `/email/resend` → MSG91 `retryOtp`, shared cooldown, `retryAfterSec`), TTL policies + retention fields, index exemptions, heartbeat debounce, `npm run msg91:live`.
- **MSG91 endpoint:** send is `/widget/sendOtpMobile`. `/widget/sendOtp` is rejected for this (mobile-integration) widget ("Web requests are not allowed"); verify/retry are shared. Verified against the live API with no-SMS probes.
- Not built: notification read/mark-read API, admin-inbox read API, forgot-password (the design has no passwords — see below).

## Scheduled jobs on Cloud Scheduler
Set `JOBS_SECRET` (≥ 32 chars) on the server and leave `ENABLE_JOBS` unset (use one scheduler, not both). Then, once per job (`<host>` = deployed server URL):
```bash
gcloud scheduler jobs create http speedmoney-expire-grants --location=<region> --schedule="*/15 * * * *" \
  --uri="https://<host>/internal/jobs/expireGrants" --http-method=POST --headers="X-Job-Secret=<JOBS_SECRET>"
gcloud scheduler jobs create http speedmoney-expire-stale-pending --location=<region> --schedule="0 2 * * *" \
  --uri="https://<host>/internal/jobs/expireStalePending" --http-method=POST --headers="X-Job-Secret=<JOBS_SECRET>"
gcloud scheduler jobs create http speedmoney-abandon-sessions --location=<region> --schedule="30 2 * * *" \
  --uri="https://<host>/internal/jobs/abandonSessions" --http-method=POST --headers="X-Job-Secret=<JOBS_SECRET>"
```
Responds `{ job, processed }`. 404 when `JOBS_SECRET` is unset, 401 on a wrong secret. A shared secret was chosen over Scheduler's OIDC token to avoid adding a token-verification dependency; switch to OIDC if the secret must not live in the job config.

## TTL policies (declared in `firestore.indexes.json` → `fieldOverrides`, deployed with the indexes)
| Collection (group) | TTL field | Lifetime |
|---|---|---|
| `auth_proofs` | `expiresAt` | 10 min after issue/verify |
| `otp_throttle` | `expiresAt` | end of the 1h window |
| `idempotency` | `expiresAt` | 24 h |
| `onboarding_sessions` | `purgeAt` | 30 d after completed/abandoned (`sessionRetentionDays`) |
| `profile_edit_requests` | `purgeAt` | 90 d after terminal state (`requestRetentionDays`) |
| `events` (device_events) | `expireAt` | 180 d (`deviceEventRetentionDays`) |
| `notifications`, `admin_inbox` | `expireAt` | 90 d (`notificationRetentionDays`) |

Firestore TTL deletes lazily (typically within ~24 h), so code never trusts TTL for correctness — it always re-checks expiry itself. `onboarding_sessions.expiresAt` (7-day abandon) is deliberately **not** a TTL field: the job must soft-delete before anything is purged. Retention periods are assumptions (report leaves them open) — change in `config.policy`.

## Phase 5–8 deviations
1. `profile_edit_locks/{uid}` (new, server-only): `{ activeGrant:{requestId, fields, until}, cooldownUntil }`. Guard reads one doc; "one active grant" is structural; reject cooldown lives here (resolves open point 2).
2. No `onProfileRequestWritten` trigger: notifications are written in the same transaction as the state change (`users/{uid}/notifications`, shared `admin_inbox`). Per-admin `admins/{uid}/inbox` needs an admin roster.
3. `profile_edited` audit stores changed **field names** only, not values. No `device_events` row on profile edit (PATCH carries no device info).
4. Grant window is `≤ 72h` (report §7) and must be in the future.
5. `abandonSessions` deletes the Firebase Auth user and frees `phone_index`/`email_index`; `users`/session docs stay, marked `abandoned`. Completed sessions get `expiresAt: null`.
6. Rate limiters are skipped when `NODE_ENV=test`.
7. Deploying `firestore.rules` replaces the rules of the whole database; the repo-root `firebase.json` points at `sm-customer/` rules — merge before deploying.

## Ops to do before production
- Firestore **TTL policies** on `expiresAt` for `auth_proofs`, `idempotency` (and optionally `otp_throttle`).
- Deploy `firestore.indexes.json`.
- Decide where jobs run (in-process vs Cloud Scheduler) and set `ENABLE_JOBS`.

## Decisions made while implementing (deviations from the report)
1. `/api/auth/register` consumes `phoneProof` and creates the session at `mobileVerified`; **`/api/onboarding/mobile` removed** (it would double-consume the proof).
2. Added `POST /api/auth/login` (phoneProof → custom token) — needed for resume/returning users; `phone/verify` returns `userExists` so the client picks login vs register.
3. `phone/start` returns `proofId` (challenge id); MSG91 `reqId` is kept server-side and bound to the phone/email, so a client can't verify OTP A against subject B.
4. Email OTP endpoints require a signed-in user at `mobileVerified` (report listed them public) — stops anonymous email spam.
5. `device_events/{uid}/{eventId}` is an invalid Firestore path (3 segments) → implemented as `device_events/{uid}/events/{eventId}`. Fix §5/§11 of the report and the rules.
6. OTP abuse guards beyond the report: 30s resend cooldown + 5/hour per subject (`otp_throttle`), 5 verify attempts per proof, IP rate limits.
7. `ALLOW_DEV_OTP_BYPASS=true` (non-production only) skips MSG91; OTP is `123456`.

## Still open
1. Decision #9 says `< 72h`, §7 says `≤ 72h` — implemented `≤`; change `validateGrantUntil` if `<` was meant.
3. MSG91 widget must have the **email channel enabled** in the dashboard for email OTP to work.
4. No minimum age check on DOB (not in the report) — add 18+ if required for lending.
5. ~~Abandoned-account cleanup~~ — done in `abandonSessions`.

## Run
```
cd server && cp .env.example .env && npm run dev
```
