# SpeedMoney Plus: pre-release security and bug audit

**Date:** 2026-12-05 · **Branch:** `main` (working tree, including uncommitted changes)
**Scope:** `server/` (every route and the service behind it), `functions/`, `server/firestore.rules`, the customer, agent and admin Flutter apps (Dart code, Android config, built APKs), CI, Docker and scripts.
**Method:** manual code review, inspection of the built APKs, `npm audit`, `flutter analyze`, and the test suites.

## Verdict

**Not ready to release.** There are 2 critical and 2 high findings. All four are build or configuration problems, and each takes under an hour to fix. Request handling on the server is well built (see [What is already solid](#what-is-already-solid)): no IDOR, authentication bypass or payment-tampering paths were found. The medium items are mostly missing business controls (four-eyes, per-person limits) and deployment settings.

## Summary

| ID | Severity | Area | Finding |
| --- | --- | --- | --- |
| C1 | Critical | Apps | Cloudinary API **secret** ships inside all three APKs: full access to every KYC file |
| C2 | Critical | Apps | Release builds are signed with the **debug** key |
| H1 | High | Customer app | MSG91 widget token ships in the APK: anyone can send OTP SMS at your cost |
| H2 | High | Infra | Production sits on a shared, development-configured Firebase project |
| M1 | Medium | Admin auth | Admin two-factor authentication is optional |
| M2 | Medium | Money controls | One admin can approve, verify the bank account, pay out and reverse payments alone |
| M3 | Medium | Agent | An agent's self-reported cash payment closes the loan and issues the NOC immediately |
| M4 | Medium | Lending rules | Rejection cap, cool-down and one-loan lock are per account, not per person |
| M5 | Medium | Customer auth | A phone OTP alone signs into the account; no daily cap on attempts |
| M6 | Medium | Firebase Auth | Client-side sign-up is open: anyone can pre-claim an email and block that person's registration |
| M7 | Medium | Apps | Android backup is enabled, so auth tokens can be backed up and restored on another device |
| M8 | Medium | Server | `trust proxy` is hard-coded: per-IP rate limits can be spoofed or shared depending on the deployment |
| M9 | Medium | Deploy | No production image for the PDF worker: documents would never render |
| B1 | Bug | Admin | Customer search by phone never finds anyone |
| L1–L14 | Low | Various | Enumeration, validation gaps, hardening and hygiene (see below) |

**Status (updated 2026-12-05):**

- **C1, H1:** removed from the app `.env` files. Rotating the Cloudinary secret and the MSG91 token is still open, and so is rebuilding the APKs.
- **C2:** deferred by the owner.
- **H2:** acknowledged by the owner.
- **B1:** fixed, with an integration test.
- **L14:** `*.apk` is now git-ignored.

---

## Critical

### C1. Cloudinary API secret shipped inside all three APKs

- **Where:** `customer/.env`, `agent/.env`, `admin/.env` contain `CLOUDINARY_API_KEY` and `CLOUDINARY_API_SECRET`. Each app bundles its `.env` as an asset (`customer/pubspec.yaml:85`, `agent/pubspec.yaml:75`, `admin/pubspec.yaml:78`).
- **Evidence:** `assets/flutter_assets/.env` inside each built `app-debug.apk` contains `CLOUDINARY_API_SECRET`. No Dart code reads it: the apps don't use it at all.
- **Impact:** anyone who unzips an APK gets full Admin API access to the Cloudinary account the server uses for KYC files and generated documents. They can list, download, overwrite and delete every Aadhaar, PAN, selfie and signature image, and every agreement and NOC. Once an APK leaves your hands, this is a personal-data breach under the DPDP Act.
- **Why CI missed it:** the `secrets` job only scans committed files. The app `.env` files are git-ignored, and the Flutter job builds from `.env.example` (`.github/workflows/ci.yml:47`). Real builds use the real `.env`.
- **Fix:**
  1. Delete every `CLOUDINARY_*` line (and `MSG91_WIDGET_TOKEN`, see H1) from the three app `.env` files. Nothing in the apps uses them.
  2. **Rotate the Cloudinary API secret.** Debug APKs containing it exist on disk and may already be on test phones, so treat it as leaked.
  3. Run the secret check against the `.env` that `flutter build` actually packages, as a pre-build step, not only in CI.

### C2. Release builds are signed with the debug key

- **Where:** `customer|agent|admin/android/app/build.gradle.kts:40`: `signingConfig = signingConfigs.getByName("debug")`.
- **Impact:** Play Console rejects debug-signed bundles, and a debug signature proves nothing about who built the app. The SHA fingerprints registered for Google and Firebase are the debug ones.
- **Fix:** create an upload keystore and a `key.properties` file (already git-ignored), add a `release` signing config, and enable Play App Signing. Then register the release and Play signing SHA-1/SHA-256 fingerprints on all three Firebase Android apps.

## High

### H1. MSG91 widget token shipped in the customer APK

- **Where:** `MSG91_WIDGET_TOKEN` (with `MSG91_WIDGET_ID`) in `customer/.env`. Confirmed present in the built APK; no Dart code uses it.
- **Impact:** the token authorises `sendOtpMobile` and `retryOtp` against your MSG91 widget directly. That skips the server's per-number cooldown and hourly cap (`server/src/auth/proof.service.js`), so anyone can trigger SMS sends (SMS pumping) and drain your credits.
- **Fix:** remove the token from `customer/.env`, rotate it in the MSG91 dashboard, and keep it server-only.

### H2. Production sits on a shared, development-configured Firebase project

- **Where:**
  - `.firebaserc` points at `v-max-df646`. That project's `google-services.json` also registers `com.example.v_max` and `com.speedmoney.user`, and `firebase_options.dart` uses the iOS bundle ID `com.example.vMax`.
  - `server/.env` runs with `NODE_ENV=development` and `DEV_RELAX_LIMITS=true`, against the live project, using a downloaded service-account key.
  - `npm run tunnel` can put that server on the public internet.
- **Impact:**
  1. `firebase deploy --only firestore` replaces **every** rule in that database (the warning is at `firestore.rules:3`), which would break or open up the other apps.
  2. Other apps' users share the Auth tenant. Their tokens have no `role` claim, so the API rejects them, but sign-up abuse (M6) crosses over.
  3. A development server on live data has its rate limits off and returns verbose errors, and tunnelling publishes it as-is.
- **Fix:**
  - Create a dedicated production Firebase project and keep this one for development, with per-environment `google-services.json` and `firebase_options.dart`.
  - Give production `NODE_ENV=production`, with secrets only from Secret Manager (`APP_SECRETS`) and Cloud Run's service identity instead of a key file.
  - Never tunnel a development server that points at live data.

## Medium

### M1. Admin two-factor authentication is optional

`server/src/admin/auth/adminAuth.service.js:39` asks for a second factor only if the admin chose to enrol. The `super_admin` and `admin` roles hold `pii.read`, `loans.disburse` and `staff.manage` behind a password alone.
**Fix:** require TOTP enrolment for every admin role, or at least `super_admin` and `admin`. Until enrolment is done, refuse all routes except `/2fa/setup` and `/2fa/enable`.

### M2. One admin can move money end to end

`PAYOUT_SEPARATION` defaults to `false` (`server/src/config/index.js:29`). With that, the same admin can:

- approve the loan;
- verify the bank account (`loans/bank.service.js:54`), which is accepted even when `bank.nameMatches` is false;
- start and confirm the payout (`loans/disbursement.service.js:131`);
- reverse any payment, including agent cash (`loans/payments.service.js:204`).

Waivers and restructures already require a second admin.
**Fix:**

- Set `PAYOUT_SEPARATION=true` in production.
- Make `verifyBank` refuse a name mismatch unless the admin enters an override reason.
- Require a second admin for payment reversals.

### M3. An agent's self-reported cash payment closes the loan immediately

`loans/agent.service.js:104` (`recordCash`) and `:132` (`collect`) record cash on the agent's word alone. If the amount clears the balance, the loan closes, the NOC is issued and the customer's single-loan lock is released, all before any cash reaches the office. The only control is the later handover. Combined with M2, a colluding agent and admin can reverse a real cash payment and keep the money.
**Fix:**

- Cap cash per collection and per day.
- When agent cash would close a loan, hold the NOC until the office confirms the handover.
- Alert when an agent's cash in hand stays high for too long.

### M4. Lending limits are per account, not per person

The rejection cap, cool-down and one-open-loan lock live in `lending_profiles/{uid}` (`loans/lending.js`, `loans/application.service.js:86`). Two ways around them:

- **New account:** a rejected person registers again with a new SIM and email and applies with the same PAN or Aadhaar. A duplicate PAN only adds 40 to the risk score (`risk/risk.service.js:24`); it does not block the application.
- **Force archive:** archiving a customer who has a disbursed loan (`admin/adminUsers.service.js`, `archive`) frees their phone and email, so re-registering creates a new account while the debt stays on the archived one. *Update 2026-12-05: erase was replaced by archive, and freeing the phone/email so re-registration creates a new account is the owner's decision. The KYC-fingerprint block below is what keeps that from becoming a limit bypass.*

**Fix:**

- At KYC submission, block the application when the PAN or Aadhaar fingerprint belongs to another account that has an open loan, an active cool-down or the rejection cap.
- On force archive with a disbursed loan, consider refusing (or at least flagging the new account) until the loan is closed.

### M5. A phone OTP alone signs into the account

"Skip & sign in" (`auth/auth.service.js:157`) turns a password-reset OTP into a full session. The throttle allows 5 sends per hour, each with 5 tries (`auth/proof.service.js:47`), and there is no daily cap. With a 4-digit OTP that is 25 guesses an hour, indefinitely.
**Fix:**

- Confirm that the MSG91 widget sends 6-digit codes.
- Add a per-number daily cap (for example, 10 sends).
- Email the account owner on every reset and every OTP sign-in.
- Consider requiring the email OTP as well for OTP-only sign-in.

### M6. Firebase client-side sign-up is open

With the public API key, anyone can call Firebase `accounts:signUp`. The API rejects these users because they have no `role` claim, but they still occupy email addresses. Email OTP start (`auth/auth.service.js`, `emailStart`) treats any existing Auth user as `EMAIL_IN_USE`, so an attacker can pre-claim a victim's email and block their registration.
**Fix:**

- In Identity Platform settings, turn off "Enable create (sign-up)". The server creates users with the Admin SDK, which is unaffected.
- Turn on email enumeration protection.
- Restrict the API keys to your apps (package name + SHA fingerprint) and to the APIs they need.

### M7. Android backup is enabled

None of the three manifests sets `android:allowBackup` (the `<application>` tag is at line 9 in customer, line 4 in agent and admin), so it defaults to `true`. The Firebase Auth refresh token and SharedPreferences then go into device and cloud backups, and can be restored on another device.
**Fix:** set `android:allowBackup="false"` and add `android:dataExtractionRules` that exclude everything.

### M8. `trust proxy` is hard-coded to 1

`server/src/app.js:10`. This is correct with exactly one proxy hop (Cloud Run on its own). Without a proxy, clients can set `X-Forwarded-For` and dodge every per-IP limiter (OTP, admin and agent login). Behind a load balancer in front of Cloud Run, every user shares one IP bucket.
**Fix:** read the hop count from an environment variable, set it per deployment, and check `req.ip` in staging.

### M9. The PDF worker has no production image

- The `Dockerfile` skips the Chrome download (`server/Dockerfile:7`).
- `node:22-slim` lacks Chrome's system libraries.
- CI builds only the API image.
- Production does not start the worker inside the API process (`server/src/server.js:16`).

So sanction letters, invoices and NOCs would stay `pending` forever.
**Fix:** add a worker Dockerfile (for example, on the official Puppeteer image, or with the Chromium dependencies installed), build it in CI, deploy it as its own service or job, and test one render after deploy.

## Bugs

### B1. Admin customer search by phone never finds anyone

`server/src/insights/insights.service.js:38` looks up `phone_index/9876543210`, but the index is keyed in E.164 (`phone_index/+919876543210`; see `register` in `auth.service.js`). The admin app sends the bare 10-digit number (`admin/lib/features/customers/data/customers_repository.dart:31`). No test covers phone search.
**Fix:** look up `` `phone_index/+91${q.phone}` `` and add an integration test.

L4 and L5 below are also functional bugs.

## Low

| ID | Finding | Where | Fix |
| --- | --- | --- | --- |
| L1 | Account enumeration: `/auth/phone/start` answers `PHONE_IN_USE` or `USER_NOT_FOUND` before any OTP is sent | `auth/auth.service.js:17` | Accept as a conscious trade-off, or return a generic answer |
| L2 | `resetPassword` lacks the role and disabled checks that `signInWithResetProof` has, and changes the password before spending the proof | `auth/auth.service.js:137–144` | Add the same guards, and spend the proof first. Safe today only because `phone_index` holds customers alone |
| L3 | The e-sign OTP is bound to the customer but not to the loan | `loans/agreement.service.js` (`startEsign`) | Bind `loanId` and `kfsHash` into the proof |
| L4 | Some path IDs reach Firestore unvalidated, so a malformed ID returns 500 instead of 404 | `profile/edit-requests/editRequest.service.js:63, 92`; `loans/fieldops.service.js:118`; `/staff/:id/2fa/reset`; device `deviceId` accepts `.` and `..` (`devices/device.service.js:9`) | Validate with the `param()` / `ID()` pattern everywhere |
| L5 | Suspended customers get 403 on `POST /payments/verify`, `/foreclosure/order` and `/cooling-off/order`, although policy says they can still repay | `loans/customer.routes.js:22` | Add these paths to the `writableAccount` allow list |
| L6 | Admin and agent login share one rate-limit bucket (10 tries per 15 minutes per IP, combined) | `agent/agentAuth.routes.js:24` | Give agent login its own limiter |
| L7 | Support (`loans.read`) sees the date of birth in the customer dossier, while the loan view hides it from roles without `pii.read` | `insights/insights.service.js:59` | Drop `dob` unless the caller has `pii.read` |
| L8 | Payment orders accept 1 paisa; each one creates a Razorpay order and QR | `loans/payments.service.js:271` | Set a minimum amount and cap open orders per loan |
| L9 | Public `/health` reveals the environment and whether the server is on live data or the emulator | `server/src/app.js:32` | Return only `status` |
| L10 | The apps fall back to `http://127.0.0.1:8860` and `development` when `.env` is missing | `*/lib/core/config/app_config.dart` (customer `:25`) | In release builds, assert an `https` URL and `APP_ENV=production` |
| L11 | Agent passwords have no rules (owner's decision, 2026-12-04). Agents see borrower phones and addresses and record cash | `admin/staff.service.js:103, 131` | Accepted risk; consider a minimum of 8 characters |
| L12 | The webhook event-ID header is not covered by the signature. Replaying an old signed body under a new ID moves no money, but it creates review records and admin alerts | `loans/payments.service.js:440` | Also de-duplicate parked reviews on the gateway payment ID |
| L13 | Dependency CVE: `websocket-driver` ≤ 0.8.2 (GHSA-mxfr-rg9v-vp3c, GHSA-pgmr-8h6h-x8vv, rated high), pulled in by the Firebase SDK. The server runs no websocket server, so real exposure is low | `server/package-lock.json` | `npm audit fix`. `functions/` has 0 vulnerabilities |
| L14 | Repo hygiene: a 35 MB third-party APK (`com-whizdm-moneyview-…apk`) sits in the repo root and isn't git-ignored. The Android namespaces are `com.example.*` (cosmetic; the `applicationId` is correct) | repo root, `build.gradle.kts:9` | Move the APK out of the repo; rename the namespaces |

---

## What is already solid

These were checked and found correct, so they need no further work before release:

- **Firestore rules:** deny by default. Clients may read only their own documents and may never write.
- **Authorization:** every customer loan route checks ownership on the server (an unknown loan and someone else's loan both return 404). Agent routes check that the loan is assigned to that agent. Every admin route names its permission, and anything not granted is denied.
- **Payments:**
  - The webhook HMAC is computed over the raw bytes.
  - The amount and status always come from the gateway, never from the app.
  - Settlement happens exactly once per gateway payment ID.
  - Payments that can't be applied are parked for staff instead of dropped, and a reconciliation job catches missed webhooks.
- **Personal data:** AES-256-GCM envelope encryption with per-field binding (AAD); allow-listed response fields; the audit record is written *before* any full ID number or document link is returned; logs redact Aadhaar and PAN.
- **Staff authentication:**
  - Passwords are hashed with scrypt, and an unknown email takes the same time as a wrong password.
  - Accounts lock after repeated failures.
  - Live status and token revocation are checked on every request, and sessions end after at most 12 hours.
  - TOTP codes cannot be replayed.
- **Production config fails closed:** the server refuses to start in production with the fake gateway, the memory stores, the OTP bypass, or live Razorpay keys outside production.
- **Documents:** template values are escaped, the headless browser blocks every network request, and CSV exports neutralise spreadsheet formulas.
- **Apps:** FLAG_SECURE on all three apps; no tokens or personal data in logs; the session-lock route guard works.

## Not covered

- Live console settings: Firebase Auth / Identity Platform, API key restrictions, Cloudinary access mode, MSG91 OTP length, Razorpay webhook setup.
- iOS. It is not release-ready either: the bundle ID is still `com.example.vMax`.
- Dynamic testing against a deployed server.

## Suggested order before release

1. **C1 + H1:** strip the secrets from the app `.env` files, rotate the Cloudinary secret and MSG91 token, rebuild.
2. **C2:** release keystore, Play App Signing, Firebase SHA fingerprints.
3. **H2:** dedicated production Firebase project; production environment through Secret Manager.
4. **M1, M2, M6, M7, M8, M9:** mostly configuration, plus small code changes.
5. **B1, M3, M4, M5:** code changes with tests.
6. **Low items:** backlog.

## Verification run (2026-12-05)

| Check | Result |
| --- | --- |
| `server` unit tests (`npm test`) | 135 passed, 0 failed, 38 skipped (the emulator suite) |
| `server` emulator integration (`npm run test:emu:iso`) | 599 passed, 0 failed, 1 skipped |
| `flutter analyze` customer / agent / admin | No issues found (all three) |
| `flutter test` customer / agent / admin | All tests passed: 119 / 80 / 221 |
| `npm audit --omit=dev` | server: 1 high (L13); functions: 0 |
| Built APK inspection (`unzip -p … assets/flutter_assets/.env`) | Cloudinary secret in all three; MSG91 token in customer |
