const { ZodError } = require('zod');
const config = require('../config');
const { redactString } = require('../security/redact');

const TRANSIENT_GRPC = new Set([4, 10, 14]); // DEADLINE_EXCEEDED, ABORTED (lock contention), UNAVAILABLE

const notFound =(_req, res) => res.status(404).json({ error: { code: 'NOT_FOUND' } });

// eslint-disable-next-line no-unused-vars
const errorHandler = (err, _req, res, _next) => {
  if (err instanceof ZodError) {
    return res.status(400).json({ error: { code: 'VALIDATION_ERROR', details: err.issues } });
  }
  // Firestore/gRPC errors carry a NUMERIC code: never echo it. Contention and timeouts are transient → ask the client to retry.
  if (typeof err.code === 'number') {
    if (TRANSIENT_GRPC.has(err.code)) return res.set('Retry-After', '2').status(503).json({ error: { code: 'BUSY' } });
    console.error('[error]', redactString(err.stack || err));
    return res.status(500).json({ error: { code: 'INTERNAL', ...(config.isProd ? {} : { message: 'internal error' }) } });
  }
  const status = err.status || 500;
  if (status >= 500 && !err.code) console.error('[error]', redactString(err.stack || err));
  res.status(status).json({
    error: { code: err.code || 'INTERNAL', ...(err.extra || {}), ...(config.isProd || status < 500 ? {} : { message: err.message }) },
  });
};

module.exports = { notFound, errorHandler };
