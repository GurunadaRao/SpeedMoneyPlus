# SpeedMoney Plus security audit (read-only)

Scope: `server/`, `functions/`, `customer/`, `agent/`, `admin/` (Android), as of 2026-12-03. Static review only. No servers, emulators or builds were run. No secret values were read; only `.env` key names, and whether a value is empty, were checked. `npm audit --omit=dev` found 0 vulnerabilities in `server/` and `functions/`.

## Summary

| Severity | Count |
|---|---|
| CRITICAL | 0 |
| HIGH | 4 |
| MEDIUM | 8 |
| LOW | 9 |
| INFO | 6 |

Part A = must fix before production (4 HIGH, 8 MEDIUM). Part B = hardening (LOW, INFO).

Areas that are sound (verified in code):
- **Webhooks and settlement.** Razorpay webhook: HMAC over the raw body (timing-safe), event-id dedupe, replay window, and `payment_refs` plus order status for exactly-once settlement (`payments.service.js`, `gateway.js`). Amounts come from the stored order or the gateway API, never the client. Webhook secrets are enforced in production by `config/index.js`.
- **Access control.** Every admin route names a permission; the table denies by default (`security/permissions.js`). Customer and agent ownership goes through `ownedLoan` and `ownLoanGuard` (someone else's loan returns 404). Tokens use `verifyIdToken(..., true)` plus a role claim; admin and agent also get a live status check and an absolute session limit. Admin PII and document URLs are audited before data is returned.
- **PII at rest.** Aadhaar, PAN, bank account and nominee phone use envelope AES-256-GCM with a context AAD (`security/pii.js`). Audit metadata passes through `redact()`.
- **Push.** Payload is PII-free, built from type, id and link only (`functions/src/push.js`). Client link routing is allow-listed (`push_links.dart`).
- **Generated PDFs.** Templates escape all text; the raw `{{{ }}}` slots are built server-side from escaped parts. Puppeteer aborts every request except `data:`, so `file://` and the network are blocked.
- **File links.** Signed links bind kind, method, ref and expiry with HMAC and `timingSafeEqual`. File refs are server-chosen (128 random bits), regex-checked and bound to the loan id. File type comes from magic bytes. Cloudinary uploads use `overwrite:false` and private delivery.
- **Other.** Firestore rules deny everything except owner reads. CSV export neutralises formula injection. CORS is deny-all in production unless allow-listed. Helmet is on. No server-side fetch takes a user-influenced URL (no SSRF). `/internal/jobs` and `/metrics` are closed unless a secret is set. No `eval` or `child_process`. The Dockerfile sets `NODE_ENV=production`, runs as non-root and copies only `src`.

---

# Part A. Must fix before production

## HIGH

### [HIGH] H-1 Cloudinary API secret (and MSG91 widget token) are bundled into all three apps
- **Files:** `customer/.env`, `agent/.env`, `admin/.env`: `CLOUDINARY_API_SECRET` and `CLOUDINARY_API_KEY` have non-empty values in all three; `customer/.env` also has a non-empty `MSG91_WIDGET_TOKEN`. `.env` is a Flutter asset in each `pubspec.yaml` (customer line 85). The guard is the `secretLikeKey` block at the end of `customer/android/app/build.gradle.kts`.
- **What is wrong:**
  - No app `lib/` code uses a Cloudinary or MSG91 key, so these values are pure leakage.
  - The Gradle guard fails only release builds; debug and profile builds only warn. Any debug APK handed to a tester contains the secret in `assets/flutter_assets/.env`.
  - The regex misses `MSG91_WIDGET_TOKEN` (it needs `AUTH_TOKEN`). The CI guard (`.github/workflows/ci.yml`) has the same blind spot and only scans files in the repository, but the real `.env` files are gitignored, so CI never sees them.
- **Impact:** If this key pair is the one the server uses (not checked; compare them), anyone with an APK can list, download, overwrite or delete every private KYC image and generated agreement in the Cloudinary account: a mass Aadhaar, PAN and selfie breach.
- **Fix:** Delete `CLOUDINARY_*` and `MSG91_*` from the three app `.env` and `.env.example` files. Rotate the Cloudinary secret now if any non-release APK left the dev machine, and rotate the MSG91 widget token. Make the Gradle guard fail every build type, and add `TOKEN` and `CLOUDINARY` to its regex and the CI regex.

### [HIGH] H-2 Release builds are signed with the debug keystore in all three apps
- **Files:** `customer/android/app/build.gradle.kts` (`release` block, `signingConfig = signingConfigs.getByName("debug")`), `agent/android/app/build.gradle.kts:40`, `admin/android/app/build.gradle.kts:40`.
- **Impact:** The debug keystore is public, so anyone can build an update Android treats as the same app. The admin and agent apps handle PII and cash, so a repackaged build is a direct fraud path. Play also rejects it. There is no `minifyEnabled`, shrink or Dart `--obfuscate` setup (production plan workstream 4, still open).
- **Fix:** Create a release keystore (use Play App Signing), keep `key.properties` out of the repository and wire `signingConfigs.release`. Enable R8 minify and shrink. Build with `--obfuscate --split-debug-info`.

### [HIGH] H-3 Money-movement controls have no real maker-checker; one admin can run a loan end to end
- **Files:** `server/src/config/index.js:27` (`PAYOUT_SEPARATION` defaults to `false`, not forced in production), `loans/disbursement.service.js:64`, `loans/admin.routes.js`, `admin/ops.routes.js`, `security/permissions.js` (the `admin` role holds `loans.decide`, `bank.verify`, `loans.disburse`, `payments.record`, `payments.reverse`, `users.manage`, `agents.manage`).
- **What is wrong:**
  - With the default, one admin can approve a loan, mark the customer's bank details verified, start the disbursement and confirm it with a free-text UTR. The UTR is only checked for format and uniqueness, never against a bank record. Bank verification is a click: no penny-drop, and the name match is advisory (`bank.service.js`).
  - No second approver exists for manual payment record (`recordManual`), payment reversal (`reverse`), foreclosure (`forecloseManual`), cooling-off exit, gateway refund (`refunds.refund`), customer erase and suspension, or loan soft-delete. Only waivers, write-offs, restructures and top-up decisions are four-eyes.
  - `admin` can also create an agent with a password it chose, assign it to loans, sign in as that agent and record cash.
- **Exploit:** A rogue or compromised admin approves a loan for an accomplice, verifies the accomplice's account and enters a made-up UTR. The loan goes `ACTIVE` with a schedule and no money check. Or they record a fake `bank_transfer` to close a loan, or reverse real payments, with no peer review.
- **Fix:** Make `PAYOUT_SEPARATION` mandatory in production (refuse to boot with it false) and also reject `confirm` by whoever ran `approve`. Add a request/approve pair, reusing the `adjustments.decide` pattern, for `recordManual`, `reverse`, `forecloseManual`, `coolingOffManual` and `refund` (at least above a threshold, no self-approval). Reconcile the UTR against the imported bank statement (`accounting/reconciliation.service.js`) before `ACTIVE`. Split the `admin` role so nobody holds both ends of one flow.

### [HIGH] H-4 Two-factor authentication is optional for every admin role, including those that read full Aadhaar/PAN or move money
- **Files:** `admin/auth/adminAuth.service.js` (`login` returns a `customToken` unless `twoFactor.isEnabled(id)`), `admin/auth/twofactor.service.js`.
- **What is wrong:** Nothing forces enrolment. `super_admin`, `admin` and `underwriter` can sign in with email and password alone. Agents (who handle cash) have no second factor.
- **Impact:** One phished or reused password gives full `pii.read` (decrypted Aadhaar, PAN, account numbers), payment recording and reversal, and for `super_admin` staff management. The lockout (5 attempts, 15 minutes) does not stop credential stuffing spread over many IPs.
- **Fix:** Require enrolment at first login for every admin role (refuse or restrict the token until done). Enforce it in `verifyAdminAuth` (check the `admin_2fa` doc, or add an `mfa` claim at mint time), at minimum for accounts holding `pii.read`, `payments.*`, `staff.manage` or `config.manage`.

## MEDIUM

### [MEDIUM] M-1 Production safety guards are fail-open on `NODE_ENV`
- **File:** `server/src/config/index.js:4,67,112`.
- **What is wrong:** `NODE_ENV` defaults to `development`, and every refusal (fake gateway, memory stores, `ALLOW_DEV_OTP_BYPASS`, `DEV_RELAX_LIMITS`, `DEV_PUBLIC_URL`, and the fallback webhook and doc-signing secrets) is conditional on `isProd`. The Dockerfile sets `NODE_ENV=production`, so a normal deploy is fine. But a worker, staging service or hand-made Cloud Run revision that omits it silently gets the fake gateway, memory stores and the public string `dev-webhook-secret-not-for-production`, so a forged signed webhook is possible. Line 112 also allows the `123456` OTP bypass with `NODE_ENV=test` and no emulator.
- **Fix:** Treat `process.env.K_SERVICE` (set by Cloud Run) as production too, and throw if it is set while `NODE_ENV !== 'production'`. Drop the `NODE_ENV !== 'test'` escape on line 112.

### [MEDIUM] M-2 Customer account takeover with SMS OTP alone; OTP-pumping and enumeration exposure
- **Files:** `auth/auth.service.js:16-20,138-170`, `auth/auth.routes.js`, `middleware/rateLimiters.js:17-18`.
- **What is wrong:**
  - `resetPassword` and `signInWithResetProof` ("Skip & sign in") need only a verified phone OTP. No second factor, no device-binding check, no cooling period, no notice to the old device. A SIM swap or intercepted SMS gives full account access.
  - `/api/auth/phone/start` for `register` accepts any phone with only a per-IP limit (20 per 15 minutes) and a per-number cap (5 per hour). With no CAPTCHA or App Check, an attacker rotating IPs can pump OTP SMS to arbitrary numbers at MSG91's cost.
  - Responses differ (`PHONE_IN_USE`, `USER_NOT_FOUND`, `EMAIL_IN_USE`), so phone numbers and emails can be enumerated.
- **Fix:** After a reset or OTP sign-in, notify other devices and hold new payouts and bank changes for 24 to 48 hours. Add Firebase App Check (Play Integrity) or a CAPTCHA on `/phone/start` and `/email/start`, plus a global daily cap. Return a generic response for `reset` whether or not the phone is registered.

### [MEDIUM] M-3 Sensitive customer data is kept permanently and erasure does not remove the KYC
- **Files:** `config/index.js:192` (`piiRetentionDays: null`, decision D-D), `admin/adminUsers.service.js` (`erase`).
- **What is wrong:** The full Aadhaar number (encrypted), PAN, bank account, KYC images and selfies are kept forever. `erase` clears the `users` profile and the Auth user but leaves `loan_pii`, `loan_documents`, the Cloudinary files and the nominee data. Holding the full Aadhaar number and not honouring erasure for the images is a compliance risk (Aadhaar rules, DPDP Act). This needs a legal decision, but the code currently cannot comply.
- **Fix:** Set a retention period and switch on `purgePii`. Avoid storing the full Aadhaar number (keep a masked value plus the document image, or tokenise). Make `erase` queue file deletion and PII purge for closed loans, with an explicit recorded legal-hold exception.

### [MEDIUM] M-4 No self-service password change for admins or agents, and the creator knows the password
- **Files:** `admin/staff.service.js` (`createAdmin`, `createAgent`, `setAdminPassword`, `setAgentPassword`), `admin/auth/adminAuth.routes.js` and `agent/agentAuth.routes.js` (no password route).
- **What is wrong:** A super_admin or admin picks the staff member's password and hands it over, and the staff member can never change it. The creating admin keeps working credentials for every account they made, agents included, and actions done with them are attributed to the staff member in the audit trail.
- **Fix:** Add a `mustChangePassword` flag set on create and on admin reset and enforced at login. Add `POST /auth/password` (current and new password) that revokes other sessions. Use a generated one-time password at creation.

### [MEDIUM] M-5 The `support` role sees full phone, email, date of birth and address despite being documented as "masked data only"
- **Files:** `security/permissions.js` (`support` role, comment "masked data only"), `loans/adminLoans.service.js:24` (`applicantView` returns `email`, `phone`, `dob`, `gender` and the whole `address`), reached by `GET /api/admin/loans/:id` with `loans.read`.
- **Impact:** The audited `pii.read` gate protects Aadhaar, PAN and bank numbers, but the same endpoint hands the rest of the identity to every staff member with `loans.read`, unaudited. Staff can harvest it in bulk with `/loans?limit=50` and the per-loan GET.
- **Fix:** Return masked phone and email and only city and state unless the caller has `pii.read`, and audit that read the same way.

### [MEDIUM] M-6 Rate limiting is in-process and per instance
- **File:** `middleware/rateLimiters.js` (express-rate-limit default memory store).
- **What is wrong:** The plan is Cloud Run with min instances 0 and autoscaling. Counters reset on cold start and are not shared, so the real limit is `limit x instances`. Admin and agent login (10 per 15 minutes) and the OTP IP limits are weakened. The Firestore per-account and per-number backstops survive. All limiters are keyed by IP only, so users behind one carrier NAT share a bucket.
- **Fix:** Use a shared store (Firestore or Redis) for express-rate-limit, and key authenticated routes by uid. Keep the IP limit loose for NAT.

### [MEDIUM] M-7 Mobile app hardening is absent (already tracked as workstream 4)
- **Files:** `customer|agent|admin/android/app/src/main/AndroidManifest.xml`, `MainActivity.kt`.
- **What is wrong:**
  - No `FLAG_SECURE`, so screenshots and screen recording work on KYC, agreement and PII screens. The admin app shows decrypted Aadhaar and PAN.
  - `android:allowBackup` is not set, so it defaults to true and app data can be pulled with `adb backup` or cloud backup.
  - No root, tamper or hook detection, no certificate pinning, no obfuscation. Device `riskFlags` are client-reported and never enforced (`devices/device.service.js`).
  - There is no `networkSecurityConfig`. Cleartext is blocked in release only by the platform default. Debug manifests for customer and admin set `usesCleartextTraffic="true"`, which is fine for debug only.
- **Fix:** Set `FLAG_SECURE` on sensitive screens, `allowBackup="false"` with `dataExtractionRules`, and a `networkSecurityConfig` with cleartext off and SPKI pins (current plus backup). Add freeRASP or Play Integrity and enforce the verdict server-side on payment and KYC endpoints.

### [MEDIUM] M-8 The e-sign proof is a bare SMS OTP not bound to the loan, and a race can erase a signed agreement
- **File:** `loans/agreement.service.js:94` (`getKfs` does a non-transactional `agreementRef(loanId).set({... signedAt: null ...})`), plus `startEsign` and `verifyEsign`.
- **What is wrong:**
  - Race: `getKfs` reads `currentKfs` (unsigned), then `set()` overwrites the whole doc. If `verifyEsign` commits in between, the signed record, consent IP and `otpProofHash` are replaced by `signedAt: null` while the loan still shows `agreementSigned = true`. Two concurrent calls from one customer can trigger it.
  - The OTP proof is bound to the uid and type only, not the loan or `kfsHash`. It is also not an Aadhaar eSign or a DSC.
- **Fix:** Do the `getKfs` write in a transaction that only creates or updates while `signedAt` is null. Bind the proof doc to `loanId` and `kfsHash` and check both in the transaction. Confirm with counsel that OTP consent is acceptable for these agreements.

---

# Part B. Hardening

## LOW

### [LOW] L-1 Money-path races: duplicate manual reference across channels, and refund before webhook
- **Files:** `loans/payments.service.js:111` (`refKey` = `${channel}_${hash(reference)}`), `loans/refunds.service.js:41-62`.
- **What is wrong:** The same bank reference can be recorded once per manual channel (`bank_transfer`, `upi`, `cash_deposit`), so one real transfer can be credited twice. `refund` only blocks payments already `completed` in the ledger, so an admin can refund a captured payment before its webhook is processed. The webhook then credits the loan (`parseWebhook` does not re-check gateway status) after the money went back. Reconciliation flags it later as `gateway_refunded`.
- **Fix:** Use a channel-independent key for the manual channels. Have `refund` require a parked review row for that payment id, or have `settle` re-fetch the payment status first.

### [LOW] L-2 Admin 2FA failures do not count toward lockout; lockout can be used for denial of service
- **Files:** `admin/auth/twofactor.service.js:112-130`, `lib/staffAccounts.js` (`recordFailure`).
- **What is wrong:** An attacker who holds the password gets 5 new code guesses per correct login (a fresh challenge each time), limited only by `adminLoginLimiter` (10 per 15 minutes per IP, shared with `/2fa/verify`). Failed codes are audited but never lock the account. Separately, anyone can lock a known admin or agent email with 5 wrong passwords, repeatedly.
- **Fix:** Count 2FA failures into the same account lockout, and alert on repeated lockouts.

### [LOW] L-3 Unvalidated path parameters become Firestore paths in three admin routes
- **Files:** `admin/ops.routes.js:153-154` (`field.performance`, `field.setTarget` take `req.params.id` raw) and `/staff/:id/2fa/reset` (`twofactor.reset` builds `admins/${targetId}` and `admin_2fa/${targetId}`).
- **What is wrong:** Express decodes `%2F`, so an id like `a/notifications/b` forms a valid deeper document path. Impact is limited to staff already holding `agents.manage` or `staff.manage` (a stray doc under `agent_targets`, or an error), but every other route validates ids.
- **Fix:** Use `staff.staffId()` or `/^[A-Za-z0-9_-]{6,128}$/` in these three places.

### [LOW] L-4 Public document verify writes an audit event on every hit
- **Files:** `documents/document.service.js` (`verify`), `documents/verify.routes.js`.
- **What is wrong:** Anyone with one verify id (every PDF's QR carries one) can generate Firestore writes up to the per-IP limit and bloat `audit_events`, which has no TTL.
- **Fix:** Sample or aggregate this audit, or give those events a TTL field.

### [LOW] L-5 KYC upload relay has no rate limit, links are reusable, and orphan files are never purged
- **Files:** `files/links.js` (PUT `/files/upload/:ref`), `loans/kyc.service.js` (`signUpload`), `loans/jobs.js` (`purgeFiles`).
- **What is wrong:** The relay has no limiter, and a link is not single-use (Cloudinary `overwrite:false` makes later PUTs fail after the bytes already went through the server). A customer can request many signed refs, and uploads that are never submitted are never deleted (only `loan_documents` rows are purged). Files are stored as sent, with no malware scan or re-encoding, and staff open them later.
- **Fix:** Add a limiter on `/files`, cap sign requests per loan, and add a job that deletes unreferenced `kyc/*` objects older than a day.

### [LOW] L-6 Firebase client sign-up may allow email squatting (not verified)
- **File:** `auth/auth.service.js` (`emailStart` returns `EMAIL_IN_USE` if `auth().getUserByEmail(email)` finds a user).
- **What is wrong:** Customers sign in with Firebase email and password on the device, so the provider is enabled. If client self-sign-up is not disabled, anyone can pre-create an Auth user for a victim's email through the Identity Toolkit REST API. That blocks the victim's registration; the squatted user has no `role` claim, so the API rejects it. I could not check the Firebase console.
- **Fix:** Disable client sign-up (Identity Platform "Disable sign-up", or a blocking function) and create users only on the server.

### [LOW] L-7 Puppeteer runs with `--no-sandbox` and JavaScript enabled
- **File:** `documents/renderer.js:8`.
- **What is wrong:** Not exploitable today (all text is escaped, network is blocked), but any future unescaped template field would run script in an unsandboxed browser.
- **Fix:** Call `page.setJavaScriptEnabled(false)`. Run the worker container with a seccomp profile so the sandbox can stay on.

### [LOW] L-8 `/metrics` bearer token is compared with `!==`
- **File:** `app.js:41-45`.
- **Fix:** Use `crypto.timingSafeEqual` on equal-length digests, as `jobs/jobs.routes.js` does.

### [LOW] L-9 Dev credentials on the working machine; `/health` reveals the backend
- **Files:** `server/serviceAccountKey.json`, `server/.env` (keys for `FIREBASE_SERVICE_ACCOUNT_PATH`, `ALLOW_DEV_OTP_BYPASS`, `DEV_RELAX_LIMITS`), `app.js:31`.
- **What is wrong:** The service-account key is a full Admin credential for the Firebase project (file dated Oct 20). It is gitignored and dockerignored, but there is no repository or root `.gitignore` here to rely on. `/health` is public and returns `env` and `backend: emulator|live`.
- **Fix:** Use a separate dev project or only the emulator, rotate the key if it was ever shared, and return only `{status:'ok'}` from `/health`.

## INFO

- **I-1** `users` documents (phone, email, DOB, address) and `phone_index/{phone}` document ids hold plaintext personal data. Only KYC, bank and nominee numbers are envelope-encrypted. Acceptable under owner-only rules, but note it for the data-protection assessment.
- **I-2** `VERIFY_BASE_URL` defaults to `https://speedmoneyplus.in` (`config/index.js`, marked `TODO(prod)`). Every printed QR points there, so confirm the domain is controlled before the first PDF is issued.
- **I-3** `trust proxy` is `1`, correct for Cloud Run directly. Behind a load balancer or CDN, `req.ip` becomes the proxy address and all per-IP limits collapse into one bucket. Recheck if the topology changes.
- **I-4** The 15-minute client session lock in all three apps (`AppConfig.sessionTimeout`) is UI only. The real limits are the server's 12-hour session cap and token revocation, which are sound.
- **I-5** `debugPrint` of Firebase auth error codes and messages (`customer/lib/features/auth/data/auth_api_repository.dart:36,117,121`) also prints in release. No token or PII seen, but wrap in `kDebugMode`.
- **I-6** Agents self-attest cash receipts with no customer confirmation (`loans/agent.service.js:recordCash`). The agent's `cashInHand` liability and the customer's "payment received" push are the controls. Consider a customer OTP or signature above a threshold.
