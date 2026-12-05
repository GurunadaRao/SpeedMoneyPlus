const { z } = require('zod');

const schema = z.object({
  // Unset means production: the production guards (no fake gateway / memory stores / dev bypasses) must fail closed.
  NODE_ENV: z.enum(['development', 'test', 'production']).default('production'),
  PORT: z.coerce.number().int().default(4000),
  CORS_ORIGINS: z.string().default(''),
  FIREBASE_PROJECT_ID: z.string().optional(),
  FIREBASE_SERVICE_ACCOUNT_PATH: z.string().optional(),
  MSG91_WIDGET_ID: z.string().optional(),
  MSG91_WIDGET_TOKEN: z.string().optional(), // widget "tokenAuth"
  MSG91_AUTHKEY: z.string().optional(),
  ALLOW_DEV_OTP_BYPASS: z.string().optional(),
  REFERRAL_REQUIRED: z.enum(['true', 'false']).optional(), // default true; 'false' only for test fixtures
  DEV_RELAX_LIMITS: z.string().optional(),
  ENABLE_JOBS: z.string().optional(),
  PUSH_DELIVERY: z.enum(['on', 'off']).optional(), // phone pushes from this server; default on, off with the emulators
  JOBS_SECRET: z.string().min(32).optional(), // enables POST /internal/jobs/:name for Cloud Scheduler
  MESSAGING_WEBHOOK_SECRET: z.string().min(16).optional(), // HMAC key for SMS/email/WhatsApp delivery receipts; the endpoint is off without it
  MANDATE_WEBHOOK_SECRET: z.string().min(16).optional(), // HMAC key for auto-debit (NACH) callbacks; the endpoint is off without it
  // Master keys for encrypting KYC/bank data: JSON { "<version>": "<base64 of 32 random bytes>" }, plus the version
  // used for new writes. Keep old versions in the map until every record is re-encrypted (rotation).
  // Where uploaded KYC documents live. `memory` is for tests/dev only and is refused in production.
  // `cloudinary`: private files under speedmoney/kyc/<aadhaar|pan|selfies|signatures|assets>/ (src/loans/filestore.js);
  // uploads are relayed through this server (src/files/links.js), so PUBLIC_URL is needed.
  FILE_STORE: z.enum(['memory', 'firebase', 'cloudinary']).default('memory'),
  FIREBASE_STORAGE_BUCKET: z.string().optional(),
  // Four-eyes on payouts: when "true" the admin who started a payout (or verified the bank details) cannot confirm it.
  // Default off, matching the product documents (a single unified admin role). Turn on if you have enough staff.
  PAYOUT_SEPARATION: z.enum(['true', 'false']).default('false'),
  // Online repayments. `fake` is for tests/dev only and is refused in production.
  PAYMENT_GATEWAY: z.enum(['fake', 'razorpay']).default('fake'),
  RAZORPAY_KEY_ID: z.string().optional(),
  RAZORPAY_KEY_SECRET: z.string().optional(),
  RAZORPAY_WEBHOOK_SECRET: z.string().min(16).optional(),
  // The merchant UPI ID inside Razorpay's QR codes: lets the app open GPay/PhonePe/Paytm with the QR's payment filled in.
  UPI_PAYEE_VPA: z.string().trim().regex(/^[A-Za-z0-9._-]{2,256}@[A-Za-z0-9.-]{2,64}$/).optional(),
  UPI_PAYEE_NAME: z.string().trim().min(1).max(50).optional(),
  PII_KEYS: z.string().optional(),
  PII_ACTIVE_KEY: z.coerce.number().int().positive().optional(),
  // Generated PDFs (agreement, disbursement letter, EMI invoices, No Objection Certificate). `memory` is for tests/dev only.
  DOC_STORE: z.enum(['memory', 'cloudinary']).default('memory'),
  CLOUDINARY_URL: z.string().regex(/^cloudinary:\/\//).optional(), // cloudinary://<api_key>:<api_secret>@<cloud_name>
  // …or the same three values separately (as the Cloudinary console shows them).
  CLOUDINARY_CLOUD_NAME: z.string().optional(),
  CLOUDINARY_API_KEY: z.string().optional(),
  CLOUDINARY_API_SECRET: z.string().optional(),
  DOC_SIGNING_SECRET: z.string().min(32).optional(), // HMAC key for document signatures (D-F); >= 32 chars
  // Where the QR on every document points: <VERIFY_BASE_URL>/r/<verifyId>. TODO(prod): production verification domain.
  VERIFY_BASE_URL: z.string().url().default('https://speedmoneyplus.in'),
  // The base URL apps reach this server on; upload/download links (src/files/links.js) point here.
  PUBLIC_URL: z.string().url().optional(),
  FILE_LINK_SECRET: z.string().min(32).optional(), // HMAC key for those links; required in production with FILE_STORE=cloudinary
  // Local device testing: same as PUBLIC_URL (e.g. http://127.0.0.1:8860 over adb reverse), and makes the memory
  // file/document stores hand out real http links. Ignored in production.
  DEV_PUBLIC_URL: z.string().url().optional(),
});

// Production keeps every secret in ONE Secret Manager secret (fits the free tier), injected by Cloud Run as the env var
// APP_SECRETS = {"PII_KEYS":"…","RAZORPAY_KEY_SECRET":"…",…}. Its entries fill in anything not set directly (so a single
// value can still be overridden per deployment). Applied to process.env, so modules reading it directly see them too.
if (process.env.APP_SECRETS) {
  let bundle;
  try { bundle = JSON.parse(process.env.APP_SECRETS); } catch { throw new Error('APP_SECRETS must be a JSON object of strings'); }
  if (!bundle || typeof bundle !== 'object' || Array.isArray(bundle)) throw new Error('APP_SECRETS must be a JSON object of strings');
  for (const [k, v] of Object.entries(bundle)) {
    if (typeof v !== 'string') throw new Error(`APP_SECRETS.${k} must be a string`);
    if (process.env[k] === undefined) process.env[k] = v;
  }
  delete process.env.APP_SECRETS; // not passed on to child processes (e.g. the PDF renderer)
}
const env = schema.parse(process.env);
const isProd = env.NODE_ENV === 'production';

function parsePiiKeys(raw) {
  if (!raw) return {};
  let parsed;
  try { parsed = JSON.parse(raw); } catch { throw new Error('PII_KEYS must be valid JSON'); }
  return Object.fromEntries(Object.entries(parsed).map(([version, b64]) => {
    const key = Buffer.from(String(b64), 'base64');
    if (!/^[1-9]\d*$/.test(version) || key.length !== 32) throw new Error(`PII_KEYS["${version}"] must be a positive integer version with a base64 32-byte key`);
    return [Number(version), key];
  }));
}
const piiKeys = parsePiiKeys(env.PII_KEYS);
if (env.PII_ACTIVE_KEY && !piiKeys[env.PII_ACTIVE_KEY]) throw new Error('PII_ACTIVE_KEY is not present in PII_KEYS');
if (isProd && !env.PII_ACTIVE_KEY) throw new Error('PII_KEYS and PII_ACTIVE_KEY are required in production');
if (isProd && env.FILE_STORE === 'memory') throw new Error('FILE_STORE=firebase or cloudinary is required in production');
if (isProd && env.PAYMENT_GATEWAY !== 'razorpay') throw new Error('PAYMENT_GATEWAY=razorpay is required in production');
if (env.PAYMENT_GATEWAY === 'razorpay' && !(env.RAZORPAY_KEY_ID && env.RAZORPAY_KEY_SECRET && env.RAZORPAY_WEBHOOK_SECRET)) {
  throw new Error('RAZORPAY_KEY_ID, RAZORPAY_KEY_SECRET and RAZORPAY_WEBHOOK_SECRET are required when PAYMENT_GATEWAY=razorpay');
}
// Real money only in production: a development/test server must use Razorpay TEST keys (rzp_test_…), never live ones.
if (!isProd && env.PAYMENT_GATEWAY === 'razorpay' && !String(env.RAZORPAY_KEY_ID).startsWith('rzp_test_')) {
  throw new Error('Outside production PAYMENT_GATEWAY=razorpay needs Razorpay TEST keys (RAZORPAY_KEY_ID=rzp_test_…); refusing to run with live keys');
}
if (isProd && env.DOC_STORE !== 'cloudinary') throw new Error('DOC_STORE=cloudinary is required in production');
if (isProd && !env.DOC_SIGNING_SECRET) throw new Error('DOC_SIGNING_SECRET is required in production');
const cloudinaryUrl = env.CLOUDINARY_URL
  || (env.CLOUDINARY_CLOUD_NAME && env.CLOUDINARY_API_KEY && env.CLOUDINARY_API_SECRET
    ? `cloudinary://${encodeURIComponent(env.CLOUDINARY_API_KEY)}:${encodeURIComponent(env.CLOUDINARY_API_SECRET)}@${env.CLOUDINARY_CLOUD_NAME}`
    : null);
const publicUrl = (env.PUBLIC_URL || (!isProd ? env.DEV_PUBLIC_URL : '') || '').replace(/\/+$/, '') || null;
if ((env.DOC_STORE === 'cloudinary' || env.FILE_STORE === 'cloudinary') && !cloudinaryUrl) {
  throw new Error('CLOUDINARY_URL (or CLOUDINARY_CLOUD_NAME + CLOUDINARY_API_KEY + CLOUDINARY_API_SECRET) is required for the cloudinary stores');
}
if (env.FILE_STORE === 'cloudinary' && !publicUrl) throw new Error('PUBLIC_URL is required when FILE_STORE=cloudinary (uploads are relayed through this server)');
if (isProd && env.FILE_STORE === 'cloudinary' && !env.FILE_LINK_SECRET) throw new Error('FILE_LINK_SECRET is required in production with FILE_STORE=cloudinary');
if (env.FILE_STORE === 'firebase' && !env.FIREBASE_STORAGE_BUCKET) throw new Error('FIREBASE_STORAGE_BUCKET is required when FILE_STORE=firebase');

// Firebase emulator wiring. Both hosts or neither: one without the other would split Auth and data across the emulator
// and the LIVE project. The OTP bypass lets anyone sign up with 123456, so it is only allowed against the emulators.
const emulatorHosts = [process.env.FIRESTORE_EMULATOR_HOST, process.env.FIREBASE_AUTH_EMULATOR_HOST];
const usingEmulator = emulatorHosts.every(Boolean);
if (!usingEmulator && emulatorHosts.some(Boolean)) {
  throw new Error('Set BOTH FIRESTORE_EMULATOR_HOST and FIREBASE_AUTH_EMULATOR_HOST, or neither');
}
if (env.ALLOW_DEV_OTP_BYPASS === 'true' && !isProd && env.NODE_ENV !== 'test' && !usingEmulator) {
  throw new Error('ALLOW_DEV_OTP_BYPASS=true requires the Firebase emulators (FIRESTORE_EMULATOR_HOST + FIREBASE_AUTH_EMULATOR_HOST); refusing to run it against the live project');
}

module.exports = {
  usingEmulator,
  env: env.NODE_ENV,
  isProd,
  port: env.PORT,
  corsOrigins: env.CORS_ORIGINS.split(',').map((s) => s.trim()).filter(Boolean),
  firebase: { projectId: env.FIREBASE_PROJECT_ID, serviceAccountPath: env.FIREBASE_SERVICE_ACCOUNT_PATH },
  msg91: { widgetId: env.MSG91_WIDGET_ID, tokenAuth: env.MSG91_WIDGET_TOKEN, authKey: env.MSG91_AUTHKEY },
  // Never honoured in production.
  // In-process scheduled jobs (grant expiry, stale pending, abandoned sessions). Off by default:
  // abandonSessions deletes Firebase Auth users, so enable deliberately.
  enableJobs: env.ENABLE_JOBS === 'true',
  // Send FCM pushes for new notifications from this process (src/notifications/pushDelivery.js). Off by default with
  // the emulators: there is no FCM emulator, so sends would fail against the demo project.
  pushDelivery: env.PUSH_DELIVERY ? env.PUSH_DELIVERY === 'on' : !usingEmulator,
  jobsSecret: env.JOBS_SECRET,
  messagingWebhookSecret: env.MESSAGING_WEBHOOK_SECRET,
  mandateWebhookSecret: env.MANDATE_WEBHOOK_SECRET,
  pii: { keys: piiKeys, activeVersion: env.PII_ACTIVE_KEY },
  payments: {
    gateway: env.PAYMENT_GATEWAY, keyId: env.RAZORPAY_KEY_ID || 'rzp_test_fake', keySecret: env.RAZORPAY_KEY_SECRET,
    webhookSecret: env.RAZORPAY_WEBHOOK_SECRET || 'dev-webhook-secret-not-for-production', // the fallback only exists outside production (guarded above)
    // UPI app links only with LIVE keys: the payee is the live merchant, and a link to it carrying a test QR's reference
    // would move real money that no order matches.
    upiPayee: env.PAYMENT_GATEWAY === 'razorpay' && String(env.RAZORPAY_KEY_ID).startsWith('rzp_live_') && env.UPI_PAYEE_VPA
      ? { vpa: env.UPI_PAYEE_VPA, name: env.UPI_PAYEE_NAME || 'SpeedMoney' } : null,
  },
  payoutSeparation: env.PAYOUT_SEPARATION === 'true',
  fileStore: env.FILE_STORE,
  documents: {
    store: env.DOC_STORE,
    cloudinaryUrl,
    signingSecret: env.DOC_SIGNING_SECRET || 'dev-doc-signing-secret-not-for-production', // fallback only outside production (guarded above)
    verifyBaseUrl: env.VERIFY_BASE_URL.replace(/\/+$/, ''),
    downloadUrlTtlSec: 300,
    maxAttempts: 5,
  },
  storageBucket: env.FIREBASE_STORAGE_BUCKET,
  devOtpBypass: !isProd && env.ALLOW_DEV_OTP_BYPASS === 'true',
  // Local manual testing only: lifts the per-IP rate limits and the per-number hourly OTP cap (all phone
  // requests arrive from 127.0.0.1 via adb reverse). The 30s resend cooldown stays. Never honoured in production.
  devRelaxLimits: !isProd && env.DEV_RELAX_LIMITS === 'true',
  publicUrl,
  fileLinkSecret: env.FILE_LINK_SECRET,
  cloudinaryUrl,
  // Locked decisions (report §13)
  policy: {
    abandonTtlDays: 7,
    proofTtlMin: 10,
    otpMaxAttempts: 5,
    otpResendCooldownSec: 30,
    otpMaxPerHour: 5,
    // Retention (drive Firestore TTL fields; the report leaves these open, so these are assumptions)
    sessionRetentionDays: 30, // completed/abandoned onboarding_sessions
    requestRetentionDays: 90, // terminal profile_edit_requests (report §12)
    deviceEventRetentionDays: 180,
    notificationRetentionDays: 90,
    heartbeatDebounceSec: 60,
    maxGrantHours: 72,
    rejectCooldownDays: 3,
    staleRequestDays: 30,
    // Admin console login
    adminMaxFailedAttempts: 5,
    adminLockMin: 15,
    adminSessionHours: 12, // absolute limit measured from sign-in (ID token auth_time)
    agentSessionHours: 12,
    // Loan lifecycle (assumptions marked; all are policy values, change here)
    minNetDisbursalPaise: 100000, // a loan's payout (after charges) may never fall below ₹1,000
    minMonthlyIncomePaise: 1000000, // ₹10,000 (assumption)
    minApplicantAge: 21, // age on the apply date, from the onboarding DOB (user stories, former biodata step)
    maxApplicantAge: 80,
    reapplyCooldownDays: 30,
    maxRejections: 3,
    referralStartsPerDay: 5,
    referralRequired: env.REFERRAL_REQUIRED !== 'false', // every application needs a verified referrer (off only in tests)
    referralMaxResends: 3,
    referralVerifiedValidMin: 60, // a verified referral must be attached to a loan within this window
    referralUnattachedTtlHours: 24,
    reviewSlaHours: 48,
    conductVersion: '2026-01', // agent conduct guidelines; bump to require a fresh acknowledgement
    grievanceSlaDays: 14, // resolve within 14 days, then it escalates to the admins
    maxOpenGrievances: 5,
    dsrDueDays: 30, // data requests are answered within 30 days
    dueSoonDays: 3, // "EMI due soon" reminder window (customer + assigned agent)
    piiRetentionDays: null, // null = keep full KYC/bank data permanently (Phase 3 decision D-D); a number of days re-enables purgePii
    maxUploadBytes: 5 * 1024 * 1024,
    uploadUrlTtlSec: 600,
    documentUrlTtlSec: 120,
  },
};
