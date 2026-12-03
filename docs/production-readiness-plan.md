# SpeedMoney Plus — production readiness action plan (for review)

Date: 2026-12-03 · Scope: everything needed before real customers **except** identity-check APIs (Aadhaar/PAN/penny
drop/face match/CKYC), credit bureau and auto-debit (NACH/UPI AutoPay), which will be integrated separately.
Constraint: **₹0 running cost**. Every item uses a free product or a free tier; anything that is not free is marked
💰 and is optional.

Vendors available: **MSG91** (OTP today) and **Firebase Cloud Messaging (FCM)**. No email, WhatsApp or other SMS vendor.

---

## 0. Decisions (2026-12-03)

- **Android only** at launch. iOS later.
- **No scheduled backups.**
- **Play Store data-safety items** are out of this plan.
- **Build and verify everything on the local emulators now.** When the plan is done and production-ready, the emulator
  and test data are erased, the Firebase project is connected to the billing account, and the production switch
  (Section 3) is carried out once.
- **Razorpay test keys** are provided by the owner; live keys only at the production switch.

## 1. Short version (one screen)

| # | Workstream | What we do | Cost | Effort |
|---|---|---|---|---|
| 1 | **Secrets clean-up** (do first) | Remove the Cloudinary secret from the 3 apps, rotate it; keep live Razorpay keys out of dev; all server secrets (PII master keys, Razorpay, MSG91, Cloudinary, doc-signing) in Google Secret Manager | ₹0 (free tier: 6 secret versions + 10k reads/month; we fit by bundling) | 0.5 day |
| 2 | **Notifications = in-app inbox + FCM push** | Add FCM to customer, agent, admin apps; the existing push Cloud Function sends one push per inbox item; SMS/email/WhatsApp switched off cleanly; MSG91 stays for OTP only | ₹0 (FCM free; Functions within the Blaze free tier) | 2–3 days |
| 3 | **Razorpay go-live checks** | Run test mode end to end (checkout, UPI QR via tunnel, refunds, reconciliation), then switch to live keys only in production | ₹0 (no fixed fee; Razorpay's % per payment is a transaction fee, not running cost) | 1 day |
| 4 | **Mobile app hardening** | Block screenshots on sensitive screens, root/emulator/tamper detection (freeRASP free), release obfuscation, certificate pinning, no secrets in app files | ₹0 | 2 days |
| 5 | **Production runtime** | Server + PDF worker on Cloud Run, one free Cloud Scheduler job driving all jobs, document QR domain, India region | ₹0 within free tiers at launch volume | 1–2 days |
| 6 | **Monitoring** | Crashlytics (apps), Cloud Logging + Error Reporting (server), uptime check and alerts | ₹0 | 1 day |
| 7 | **Security process** | Dependabot + npm audit + OSV scan in CI, OWASP ZAP baseline scan, MobSF APK scan | ₹0 | 1 day |
| 8 | **Polish** | "SpeedMoney Plus" wording in apps, statement PDF | ₹0 | 1 day |

**Order:** 1 → 2 → 3 → 4 → 5 → 6 → 7 → 8. Items 1 and 3 need you (dashboard actions); the rest I can implement.
**Total:** about 10–13 working days.

**Not free, so left out (decide later):** SMS for anything other than OTP (MSG91 charges per SMS), email/WhatsApp
vendors, iOS (Android only at launch), a paid external VAPT, Cloud KMS, Cloud Armor, scheduled backups.
**Also out by decision:** mandatory staff 2-step sign-in, Cloudflare in front of the API, agent cash-in-hand cap,
DPDP retention schedule / breach runbook.

---

## 2. Detailed plan

### Workstream 1 — Secrets clean-up (do first)

**Why:** the Cloudinary API secret is bundled inside all three installed apps (their `.env` is an app asset), and live
Razorpay keys sit in the development `.env`. Anyone with an APK can read the first; the second risks real money in dev.

1. **You:** Cloudinary → Settings → API Keys → regenerate the secret; put the new one only in the server's secret
   store. Delete the `CLOUDINARY_*` lines from `customer/.env`, `admin/.env`, `agent/.env` (no app uses them).
2. **Me:** a CI check that fails the build if any app `.env` contains a secret-looking key (`SECRET`, `PRIVATE`, …).
3. **Me:** production server gets its secrets from **Google Secret Manager** (Cloud Run injects them as env vars — no
   code change). To stay inside the free tier (6 active secret versions), bundle values into a few JSON secrets:
   `pii-keys`, `payments` (Razorpay id/secret/webhook), `vendors` (MSG91, Cloudinary), `signing` (document-signing and
   file-link secrets).
4. **You:** live Razorpay keys only in the production secret; local dev uses `.env.razorpay-test` (already set up — the
   server now refuses non-test keys outside production).
5. Generate fresh production PII master keys (never reuse dev keys); rotation stays `npm run pii:rotate`.
   (Cloud KMS would be stronger but is 💰; Secret Manager is the ₹0 option.)

**Done when:** no secret in any app, dev uses test keys only, production secrets only in Secret Manager, CI guard green.

### Workstream 2 — Notifications: in-app inbox + FCM push (MSG91 = OTP only)

**Today:** every important event already writes an in-app notification (customer inbox, agent and admin bells). The
messaging module also has SMS/email/WhatsApp/IVR templates, but no vendor is connected, so those sends fail. Device
tokens are already stored (`users|agents|admins/{id}/fcm_tokens`) and a push sender exists in `functions/` — but Cloud
Functions need the Blaze plan, and the apps never register for push.

**Design (₹0):**
- **Channels:** in-app inbox (the record, already done) + **FCM push** (new) + MSG91 (**OTP only**, unchanged).
- **Sender = the existing Cloud Function** (`functions/`): it fires once the inbox item is committed, sends one PII-free
  push per item (exactly once via `push_receipts`), honours reminder preferences/quiet hours and deletes dead tokens.
  Cloud Functions need the Blaze plan, which the production switch links anyway; usage stays inside the free tier
  (2M invocations/month). Locally it runs in the Functions emulator (`npm run emulators`) and sends real FCM pushes
  with the project's service account (FCM has no emulator).
- **Messaging config:** a channel with no vendor connected (`sms`, `email`, `whatsapp`, `ivr` today) is *off*: messages
  are recorded as suppressed (`CHANNEL_NOT_CONFIGURED`) — no vendor call, no failure, no retries. Connecting MSG91
  transactional SMS later (💰 per SMS) switches `sms` on without other code changes.
- **No personal data in push text** (lock screens are public): "Payment received", not names, amounts or numbers. The
  app opens the inbox item for details.

| App | Push events (all already create inbox items) |
|---|---|
| Customer | application received / sent back / approved / rejected, agreement ready to sign, payout started / done, EMI due in 3 days, EMI overdue, payment received + receipt ready, part moved to next EMI, loan closed, profile-edit decision, grievance updates |
| Agent | new customer assigned, customer paid online, UPI QR payment confirmed, handover confirmed, morning overdue list |
| Admin | new application, KYC submitted / resubmitted, agreement signed (ready for payout), payment needing review, grievance escalated |

**App work** (Android; iOS needs the 💰 Apple account):
1. Add `firebase_messaging` (+ `flutter_local_notifications` for foreground display) to customer, agent and admin.
2. Ask for notification permission (Android 13+) after sign-in, register the token with the existing
   `POST …/push-token`, refresh on change, delete on sign-out (already supported by the server).
3. Tapping a push opens the right screen (loan, collection, application) through `go_router`.
4. Android channels: "Payments", "Loan updates", "Reminders" (reminders can be muted; payment confirmations cannot).

**Tests:** push only after commit, users without tokens skipped, dead tokens removed, no PII in payloads; apps
register/deregister tokens and route taps.
**Done when:** on a real phone each listed event raises a push within seconds and opens the right screen.

### Workstream 3 — Razorpay go-live checks

Already built: orders, checkout verification, signed exactly-once webhooks, agent UPI QR, nightly reconciliation,
refunds, reversals.

1. **You:** test keys into `server/.env.razorpay-test`; webhook on the tunnel URL with `payment.captured` and
   `qr_code.credited`.
2. **Together:** test matrix — checkout success / failure / app closed before verify (webhook recovers it), agent UPI
   QR (paid, expired, paid twice), partial + carry forward, refund, reconciliation report, duplicate webhook delivery.
3. **You (production):** activated Razorpay account, live keys in Secret Manager, live webhook on the production
   domain, fresh webhook secret.

### Workstream 4 — Mobile app hardening (all three apps, Android first)

| Control | How (₹0) |
|---|---|
| Block screenshots / screen recording on KYC, agreement, loan, payment and identity screens | Android `FLAG_SECURE` per screen (small platform channel) |
| Root / emulator / hook / tamper / debugger detection | **freeRASP** (Talsec free tier): warn, and block payments + KYC on compromised devices |
| Code obfuscation | release builds with `--obfuscate --split-debug-info` (symbols kept for Crashlytics) |
| Certificate pinning | pin the API's public key (SPKI hash), two pins (current + backup) so a certificate renewal never locks users out |
| No secrets in the app | CI guard from workstream 1; only public config in app assets |
| Release config | `minifyEnabled` + resource shrinking, `allowBackup=false`, no cleartext traffic in release (cleartext only for debug/localhost) |
| Local storage | confirm `shared_preferences` holds no personal data (tokens are in the Firebase SDK) |

**Done when:** release APK passes a MobSF scan with no high findings, screenshots blocked on sensitive screens, a rooted
test phone gets the warning, pinning verified with a wrong pin.

### Workstream 5 — Production runtime (₹0 within free tiers)

1. **API server on Cloud Run** in `asia-south1` (Mumbai) for RBI data localisation; min instances 0; secrets from
   Secret Manager. Confirm the free-tier terms for the region before go-live.
2. **PDF worker** as a separate Cloud Run service (Puppeteer needs ~1 GB memory); documents stay in Cloudinary (free
   plan, 25 credits/month — usage monitored).
3. **Jobs:** replace in-process timers with **one** Cloud Scheduler job (free tier = 3 jobs) calling the existing
   `POST /internal/jobs/:name` every 15 minutes with `JOBS_SECRET`; the server decides which jobs are due (late fees
   and reminders daily, cleanup hourly, PDF queue every run). No double runs with several instances.
4. **Domain:** set `VERIFY_BASE_URL` (document QR target — a TODO in config) and `PUBLIC_URL` (upload relay); HTTPS via
   Cloud Run's managed certificate.
5. **Firestore** in an India region; TTL policies on the collections that already set `expireAt` / `purgeAt`.

### Workstream 6 — Monitoring and alerting

| Need | ₹0 option |
|---|---|
| App crashes | Firebase **Crashlytics** in all three apps |
| Server errors | Cloud Logging + Error Reporting (free tier); JSON logs without personal data |
| Alerts | uptime check on `/health/ready`; alert email on error spikes, webhook failures, failing jobs (job health already tracked) |
| Payments safety | existing nightly reconciliation + daily email of mismatches |

### Workstream 7 — Security process

1. **CI:** Dependabot (npm + pub), `npm audit --omit=dev`, **OSV-Scanner**, **Semgrep OSS**; block merges on high findings.
2. **Dynamic scan:** **OWASP ZAP** baseline against a staging URL.
3. **Mobile scan:** **MobSF** (self-hosted) on every release APK.
4. A paid external VAPT (💰) is advised before scaling; the free scans are the ₹0 baseline.

### Workstream 8 — Polish

- Remaining "SpeedMoney" wording in app screens → "SpeedMoney Plus".
- Customer account statement PDF + yearly interest certificate (existing document pipeline).
- If SMS beyond OTP is ever switched on: register the template texts with DLT first.

---

## 3. Production switch (later, once, in this order)

1. Erase emulator/test data; link the Firebase project to the billing account (Blaze); Firestore in `asia-south1`.
2. Create the Secret Manager secrets (fresh production PII keys, live Razorpay keys + webhook secret, MSG91,
   Cloudinary, signing keys) — workstream 1.
3. Deploy the API and the PDF worker to Cloud Run; one Cloud Scheduler job — workstream 5.
4. Domain; set `PUBLIC_URL`, `VERIFY_BASE_URL`, live Razorpay webhook — workstream 5.
5. Turn on Crashlytics, uptime check and alerts — workstream 6.
6. Create the first super admin; release-signed, obfuscated Android builds pointing at production — workstream 4.

## 4. What I need from you

1. Approve or change this order and the "no paid add-ons" exclusions.
2. Rotate the Cloudinary secret and remove `CLOUDINARY_*` from the three app `.env` files (or tell me to do it).
3. Razorpay test keys + webhook (workstream 3).
4. At the production switch: billing account linked to the Firebase project and the production domain name.
