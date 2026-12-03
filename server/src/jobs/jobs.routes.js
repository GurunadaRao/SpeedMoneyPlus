// Cloud Scheduler → POST /internal/jobs/:name   (header: X-Job-Secret: <JOBS_SECRET>)
// Disabled (404) unless JOBS_SECRET is set. Jobs are idempotent, so retries / overlap are safe.
const crypto = require('node:crypto');
const router = require('express').Router();
const config = require('../config');
const { AppError } = require('../errors');
const jobs = require('./index');

const digest = (s) => crypto.createHash('sha256').update(String(s)).digest();

router.post('/:name', async (req, res) => {
  if (!config.jobsSecret) throw new AppError(404, 'NOT_FOUND');
  if (!crypto.timingSafeEqual(digest(req.get('x-job-secret') ?? ''), digest(config.jobsSecret))) {
    throw new AppError(401, 'UNAUTHENTICATED');
  }
  if (!jobs.names.includes(req.params.name)) throw new AppError(404, 'JOB_NOT_FOUND');
  res.json({ job: req.params.name, processed: await jobs.run(req.params.name) });
});

module.exports = router;
