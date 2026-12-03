# SpeedMoney — Operations Runbook

Covers K5–K13 and the data-localisation / retention rules (D10, D13). Keep this next to the code; update it when a limit or a vendor changes.

## 1. Environments (K7)

| Env | Firebase project | Purpose | Notes |
| --- | --- | --- | --- |
| `local` | `demo-speedmoney` (emulators) | development, `npm run test:emu:iso` | no real SMS/payments; `devOtpBypass` only here |
| `staging` | `speedmoney-staging` | pre-release, Razorpay **test** keys, MSG91 sandbox | same indexes and rules as prod |
| `production` | `speedmoney-prod` (Firestore in **asia-south1, Mumbai**) | live | `NODE_ENV=production` refuses to start without PII keys |

Config comes from environment variables only (never committed): `PII_KEYS`, `PII_ACTIVE_KEY`, `DOC_SIGNING_SECRET`, `RAZORPAY_KEY_ID/SECRET/WEBHOOK_SECRET`, `MSG91_*`, `CLOUDINARY_*`, `BUREAU_URL/BUREAU_API_KEY`, `METRICS_TOKEN`, `GIT_COMMIT`. Use the host's secret manager (Cloud Run secrets / GCP Secret Manager).

## 2. Deploy (K8)

1. CI (`.github/workflows/ci.yml`): server unit + emulator suites, functions tests, `flutter analyze` + `flutter test` for the three apps, then a Docker build on `main`.
2. Image: `server/Dockerfile` (API). The document worker uses the same image with `node src/documents/worker.js` and `PUPPETEER_SKIP_DOWNLOAD=false`.
3. Roll out behind `GET /health/ready` (Firestore reachable). `GET /health/live` is the liveness probe. Keep at least two instances.
4. Before the first deploy and after any index change: `firebase deploy --only firestore:indexes,firestore:rules --project <env>`. The root `firebase.json` still points at a stale `sm-customer/` rules path: fix it before using the root config.
5. Cloud Functions (push delivery) need the **Blaze** plan.
6. Razorpay: subscribe the webhook to payment, refund and `qr_code.credited` events, enable QR codes, set `RAZORPAY_WEBHOOK_SECRET` and `RAZORPAY_KEY_SECRET`.
7. Jobs: set `ENABLE_JOBS=true` on exactly the instances meant to run them, or call `/internal/jobs/:name` from Cloud Scheduler with the scheduler secret. Every job is idempotent.

API versioning (K5): every response carries `X-API-Version: 1`; `GET /api/version` returns `{api, version, commit}`. Breaking changes ship under a new `/api/v2` mount while v1 stays for the minimum-app-version window (`app_config/main.minAppVersion` forces upgrades).

## 3. Monitoring and SLAs (K2, K12, K13)

* `GET /metrics` (404 unless `METRICS_TOKEN` is set; then `Authorization: Bearer <token>`) exposes request counts and latency histograms per route pattern. Scrape every instance.
* `GET /api/admin/system/jobs` shows each scheduled job: healthy, failing, stale, never ran.
* Targets: API availability 99.9% monthly; p95 latency under 500 ms for reads and 1.5 s for payment writes; payment webhooks acknowledged within 5 s; reconciliation job lag under 30 min; grievance first response within the policy SLA (14 days resolution, escalated automatically).
* Alerts to configure on the metrics: 5xx rate over 1% for 5 min, `http_request_duration_ms` p95 over 1 s for 10 min, `/health/ready` failing, any job `failing`/`stale`, open `payment_mismatches`.
* Cost: Firestore reads dominate. Watch `accountingSnapshot` (one read per instalment per loan per day), `insights` list screens, and the notification inbox. Set a GCP budget alert at 50/80/100% of the monthly plan.

## 4. Backup and disaster recovery (K6)

* Enable Firestore **point-in-time recovery** (7 days) and schedule a daily managed export to a Cloud Storage bucket in the same region with object versioning and a 35-day lifecycle:
  `gcloud firestore export gs://speedmoney-backups-prod/$(date +%F) --project speedmoney-prod`
* Cloudinary assets: enable its backup add-on or export the folder weekly. Documents are re-creatable from their records (agreements, receipts, certificates) except customer uploads.
* **RPO** 15 minutes (PITR), **RTO** 4 hours.
* Restore drill, every quarter: import the latest export into `speedmoney-staging`, run `npm run test:emu:iso` against staging data shapes, and check the trial balance (`/api/admin/accounting/trial-balance`) still balances after `POST /api/admin/accounting/snapshots`.
* Region loss: re-deploy the image in another Mumbai/Delhi region pointing at the restored database; secrets are in the secret manager, not in the image.

## 5. Secret rotation (K11)

| Secret | How |
| --- | --- |
| PII master keys | add a new version to `PII_KEYS`, set `PII_ACTIVE_KEY`, run `npm run pii:rotate` to re-wrap, retire the old version only after it reports zero tokens on it. Keep the **oldest** key available: it keys the fraud blind-index fingerprints (`server/src/risk/risk.service.js`); removing it means rebuilding fingerprints |
| `DOC_SIGNING_SECRET` | rotate with a deploy; documents carry their own signature record, so verify old ones with the previous secret until they are re-signed |
| Razorpay keys / webhook secret | create the new secret in the dashboard, deploy it, then revoke the old one |
| Agent/staff passwords | staff set via admin API; sessions end when a password changes or an account is suspended |
| `METRICS_TOKEN`, scheduler secret | any time; redeploy and update the scraper |

Rotate everything annually and immediately after any suspected leak. `server/serviceAccountKey.json` is a **local development file only**: it must never be copied into an image (`.dockerignore` excludes it); production uses workload identity.

## 6. Data localisation and retention (D10, D13)

* All customer and financial data lives in Firestore `asia-south1` (Mumbai) and Cloudinary assets are stored under a region-restricted account; do not add services that copy personal data outside India.
* Decision D-D: **no data deletion**. Erasure requests (DSAR) anonymise personal fields and keep the financial record (statutory retention of loan books, 8 years). PII tokens on closed loans are purged after the retention window by the `purgePii` job; encrypted identifiers can only be read with `pii.read`, and every read is audited.
* Audit events are append-only and never purged.

## 7. Load testing (K9)

`node server/scripts/loadtest.js http://host:8080 50 30 /health/ready` prints requests/s, error rate and p50/p95/p99. Use a staging copy with `TOKEN=<customer id token>` to hit authenticated reads (`/api/loans`). Run it before each release and after any index or query change; fail the release if error rate is over 1% or p95 regresses by more than 30%.

## 8. Regulatory exports (D8, F16)

`GET /api/admin/accounting/exports/npa-register` and `/exports/loan-book` give CSVs keyed by loan id only (no names or identifiers). `GET /api/admin/audit?format=csv` exports the audit trail. The investor report (`/accounting/investor-report`) gives AUM, PAR 30/60/90, collection efficiency, gross NPA and provision coverage. Provision rates and the GST rate in `server/src/accounting/accounting.service.js` are defaults: confirm them with the auditor before relying on the reports.
