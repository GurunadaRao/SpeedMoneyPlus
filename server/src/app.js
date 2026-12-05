const express = require('express');
const helmet = require('helmet');
const cors = require('cors');
const config = require('./config');
const { corsOriginCheck } = require('./lib/cors');
const { notFound, errorHandler } = require('./middleware/errorHandler');
const { webhookLimiter } = require('./middleware/rateLimiters');

const app = express();
app.set('trust proxy', 1);
app.use(require('./ops/metrics').middleware);
app.use((_req, res, next) => { res.set('X-API-Version', '1'); next(); }); // clients can log the contract they talked to
// Request log to console. Path only (no query/body): those can carry PII or tokens.
app.use((req, res, next) => {
  const t = Date.now();
  res.on('finish', () =>
    console.log(`${req.method} ${req.originalUrl.split('?')[0]} ${res.statusCode} ${Date.now() - t}ms`));
  next();
});
app.use(helmet());
app.use(cors({ origin: corsOriginCheck({ isProd: config.isProd, allowList: config.corsOrigins }) }));
// The payment gateway signs the exact bytes it sends, so its webhook gets the RAW body (before the JSON parser).
app.use('/api/payments/webhook', webhookLimiter, express.raw({ type: '*/*', limit: '100kb' }), require('./loans/payments.webhook'));
app.use('/api/messaging/receipts', webhookLimiter, express.raw({ type: '*/*', limit: '100kb' }), require('./messaging/receipts.routes'));
app.use('/api/mandates/callback', webhookLimiter, express.raw({ type: '*/*', limit: '100kb' }), require('./loans/mandate.callback'));
// Signed file links: KYC upload relay (+ memory-store downloads for local device testing). Raw body, before the JSON parser.
if (config.publicUrl) app.use('/files', require('./middleware/rateLimiters').uploadLimiter, require('./files/links').router);
app.use(express.json({ limit: '100kb' }));

// Public document verification page (the QR target). Mounted before /api: it is HTML, not JSON.
app.use(require('./documents/verify.routes').pages);
app.get('/health', (_req, res) => res.json({ status: 'ok', env: config.env, backend: config.usingEmulator ? 'emulator' : 'live' }));
// Probes and metrics. /health/live = the process is up; /health/ready = it can reach Firestore (use it for traffic routing).
app.get('/health/live', (_req, res) => res.json({ status: 'live' }));
app.get('/health/ready', async (_req, res) => {
  try {
    await Promise.race([require('./config/firebase').db().doc('app_config/main').get(), new Promise((_r, rej) => setTimeout(() => rej(new Error('timeout')), 2500))]);
    res.json({ status: 'ready' });
  } catch { res.status(503).json({ status: 'unavailable' }); }
});
// Prometheus scrape endpoint: closed unless METRICS_TOKEN is set, and then bearer-protected.
app.get('/metrics', (req, res) => {
  const token = process.env.METRICS_TOKEN;
  const given = Buffer.from(req.get('authorization') ?? '');
  const want = Buffer.from(`Bearer ${token}`);
  if (!token || given.length !== want.length || !require('node:crypto').timingSafeEqual(given, want)) return res.status(404).end();
  return res.type('text/plain; version=0.0.4').send(require('./ops/metrics').render());
});
app.get('/api/version', (_req, res) => res.json({ api: 1, version: require('../package.json').version, commit: process.env.GIT_COMMIT || null }));
// API responses carry personal and financial data: never let a browser or proxy cache them.
app.use('/api', (_req, res, next) => { res.set('Cache-Control', 'no-store'); next(); });

app.get('/api/config', async (_req, res) => res.json(await require('./ops/ops.service').publicConfig())); // maintenance + minimum versions, no sign-in needed
app.use('/api/banners', require('./content/banners.routes')); // public: home carousel + banner pictures
app.use('/api/terms', require('./content/terms.routes')); // public: Terms and Conditions text
app.use('/api/auth', require('./auth/auth.routes'));
app.use('/api/onboarding', require('./onboarding/onboarding.routes'));
app.use('/api/devices', require('./devices/devices.routes'));
app.use('/api/profile', require('./profile/profile.routes'));
app.use('/api/loans', require('./loans/customer.routes'));
app.use('/api/me', require('./compliance/me.routes'));
app.use('/api/notifications', require('./notifications/notifications.routes'));
app.use('/api/documents', require('./documents/documents.routes'));
app.use('/api/verify', require('./documents/verify.routes').api);
app.use('/api/referrals', require('./loans/referral.routes'));
app.use('/api/agent/auth', require('./agent/agentAuth.routes')); // /login is public; the other routes verify themselves
app.use('/api/agent', require('./loans/agent.routes'));
app.use('/api/admin', require('./admin/admin.routes'));
app.use('/internal/jobs', require('./jobs/jobs.routes'));

app.use(notFound);
app.use(errorHandler);

module.exports = app;
