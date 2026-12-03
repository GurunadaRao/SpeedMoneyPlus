// Phase 4 operations: job monitoring (F17/K3) and runtime configuration — feature flags, maintenance mode and minimum
// app versions (F18/K4).
//   job_runs/{name}  = { name, lastStartedAt, lastFinishedAt, lastOk, lastCount, lastError, runs, failures }
//   app_config/main  = { flags: { <name>: bool }, minAppVersion: { customer, agent, admin }, updatedAt, updatedBy }
// Flags are read through a 20-second cache (isEnabled), so a change reaches every instance within that window.
const { z } = require('zod');
const { db, FieldValue } = require('../config/firebase');
const { AppError } = require('../errors');

const iso = (v) => (v?.toDate ? v.toDate().toISOString() : null);

// ── job runs ──
async function recordRun(name, startedAt, { ok, count = 0, error = null }) {
  const now = new Date();
  await db().doc(`job_runs/${name}`).set({
    name, lastStartedAt: startedAt, lastFinishedAt: now, lastOk: ok, lastCount: count, lastError: error ? String(error.message || error).slice(0, 300) : null,
    runs: FieldValue.increment(1), failures: FieldValue.increment(ok ? 0 : 1), ...(ok ? { lastSuccessAt: now } : {}),
  }, { merge: true });
}

// Wraps one job execution so every trigger (in-process timer, Cloud Scheduler) is recorded the same way.
async function tracked(name, fn) {
  const startedAt = new Date();
  try {
    const count = await fn();
    await recordRun(name, startedAt, { ok: true, count: typeof count === 'number' ? count : 0 }).catch(() => {});
    return count;
  } catch (e) {
    await recordRun(name, startedAt, { ok: false, error: e }).catch(() => {});
    throw e;
  }
}

// jobs = [[name, intervalMs]]. A job is `stale` when it has not finished successfully within 3 intervals (or never ran).
async function jobHealth(jobs, now = new Date()) {
  const snaps = await Promise.all(jobs.map(([n]) => db().doc(`job_runs/${n}`).get()));
  const out = jobs.map(([name, everyMs], i) => {
    const r = snaps[i].data();
    const lastOkAt = r?.lastSuccessAt?.toMillis?.() ?? null;
    const state = !r ? 'never_ran' : r.lastOk === false ? 'failing' : lastOkAt !== null && now.getTime() - lastOkAt > everyMs * 3 ? 'stale' : 'healthy';
    return {
      name, everyMs, state, lastStartedAt: iso(r?.lastStartedAt), lastFinishedAt: iso(r?.lastFinishedAt), lastSuccessAt: iso(r?.lastSuccessAt),
      lastCount: r?.lastCount ?? null, lastError: r?.lastError ?? null, runs: r?.runs ?? 0, failures: r?.failures ?? 0,
    };
  });
  return { jobs: out, healthy: out.every((j) => j.state === 'healthy' || j.state === 'never_ran') };
}

// ── runtime config ──
const FLAG = /^[a-z][a-z0-9_]{2,40}$/;
const VERSION = /^\d{1,3}\.\d{1,3}\.\d{1,3}$/;
const CACHE_MS = 20e3;
let cache = null;

const read = async () => {
  if (cache && Date.now() - cache.at < CACHE_MS) return cache.value;
  const d = (await db().doc('app_config/main').get()).data() ?? {};
  const value = { flags: d.flags ?? {}, minAppVersion: d.minAppVersion ?? {}, lendingPolicy: d.lendingPolicy ?? {}, grievanceOfficer: d.grievanceOfficer ?? null, updatedAt: iso(d.updatedAt), updatedBy: d.updatedBy ?? null };
  cache = { at: Date.now(), value };
  return value;
};
const resetCache = () => { cache = null; };
const isEnabled = async (name, fallback = false) => (await read()).flags[name] ?? fallback;

// What apps may know before signing in: maintenance on/off and the minimum version they must run. Flags are public by
// design — never put a secret or a customer-specific rule in one.
async function publicConfig() {
  const c = await read();
  return { maintenance: c.flags.maintenance === true, flags: c.flags, minAppVersion: c.minAppVersion, grievanceOfficer: c.grievanceOfficer };
}

const flagSchema = z.object({ enabled: z.boolean(), reason: z.string().trim().min(5).max(300) }).strict();
async function setFlag(adminId, name, raw) {
  if (!FLAG.test(name)) throw new AppError(404, 'NOT_FOUND');
  const b = flagSchema.parse(raw);
  await db().runTransaction(async (tx) => {
    const ref = db().doc('app_config/main');
    const cur = (await tx.get(ref)).data() ?? {};
    const now = new Date();
    tx.set(ref, { flags: { ...(cur.flags ?? {}), [name]: b.enabled }, updatedAt: now, updatedBy: adminId }, { merge: true });
    tx.create(db().collection('audit_events').doc(), { type: 'config_flag_set', uid: adminId, meta: { name, enabled: b.enabled, reason: b.reason }, at: now });
  });
  resetCache();
  return { name, enabled: b.enabled };
}

const versionSchema = z.object({ app: z.enum(['customer', 'agent', 'admin']), version: z.string().regex(VERSION), reason: z.string().trim().min(5).max(300) }).strict();
async function setMinVersion(adminId, raw) {
  const b = versionSchema.parse(raw);
  await db().runTransaction(async (tx) => {
    const ref = db().doc('app_config/main');
    const cur = (await tx.get(ref)).data() ?? {};
    const now = new Date();
    tx.set(ref, { minAppVersion: { ...(cur.minAppVersion ?? {}), [b.app]: b.version }, updatedAt: now, updatedBy: adminId }, { merge: true });
    tx.create(db().collection('audit_events').doc(), { type: 'config_min_version_set', uid: adminId, meta: { app: b.app, version: b.version, reason: b.reason }, at: now });
  });
  resetCache();
  return { app: b.app, version: b.version };
}

// The Grievance Redressal Officer details, shown in the apps and on documents (D7).
const officerSchema = z.object({
  name: z.string().trim().min(3).max(80), email: z.string().trim().email().max(120), phone: z.string().regex(/^\d{10}$/),
  address: z.string().trim().min(10).max(300), hours: z.string().trim().max(80).optional(), reason: z.string().trim().min(5).max(300),
}).strict();
async function setGrievanceOfficer(adminId, raw) {
  const { reason, ...officer } = officerSchema.parse(raw);
  await db().runTransaction(async (tx) => {
    const now = new Date();
    tx.set(db().doc('app_config/main'), { grievanceOfficer: officer, updatedAt: now, updatedBy: adminId }, { merge: true });
    tx.create(db().collection('audit_events').doc(), { type: 'grievance_officer_set', uid: adminId, meta: { reason }, at: now });
  });
  resetCache();
  return officer;
}

// ── lending policy (late fees, prepayment, EMI dates) ──
// Defaults live here; staff override them in app_config/main.lendingPolicy. Late fees are OFF until switched on.
const POLICY_DEFAULTS = {
  lateFee: { enabled: false, graceDays: 5, flatPaise: 25000, capPaise: 50000 }, // one fee per overdue instalment, never compounding
  prepayment: { enabled: true, rebateBps: 5000, feeBps: 0, minPaidInstalments: 1 }, // rebate on future interest; fee on remaining principal
  coolingOff: { enabled: true, days: 3 }, // exit window after payout: principal + interest for the days held, no penalty
  topUp: { enabled: true, minPaidInstalments: 2, minPaise: 100000, maxPaise: 5000000, feeBps: 0 }, // extra money on a loan in good standing
  restructure: { enabled: true, maxExtraInstalments: 12, maxPerLoan: 1 }, // longer schedule for the same balance, second approver
  nach: { maxBounces: 3, bounceFeePaise: 0 }, // auto-debit: a mandate pauses after this many bounces
  referralReward: { enabled: false, amountPaise: 10000, minPaidInstalments: 1, maxPerReferrerPerMonth: 5 }, // paid to the referrer once the referred loan is repaying
  // EMI day(s) of the month (1..28): one for monthly loans, two for every-15-days loans. Copied into a loan when the
  // customer picks "this month / next month", so a later change never alters a signed agreement.
  emiDates: { monthlyDay: 5, biweeklyDays: [5, 20] },
};
const emiDay = z.number().int().min(1).max(28);
const policyShape = z.object({
  lateFee: z.object({ enabled: z.boolean(), graceDays: z.number().int().min(0).max(30), flatPaise: z.number().int().min(0).max(1_000_000), capPaise: z.number().int().min(0).max(1_000_000) }).partial().strict().optional(),
  prepayment: z.object({ enabled: z.boolean(), rebateBps: z.number().int().min(0).max(10000), feeBps: z.number().int().min(0).max(1000), minPaidInstalments: z.number().int().min(0).max(24) }).partial().strict().optional(),
  coolingOff: z.object({ enabled: z.boolean(), days: z.number().int().min(0).max(14) }).partial().strict().optional(),
  topUp: z.object({ enabled: z.boolean(), minPaidInstalments: z.number().int().min(0).max(24), minPaise: z.number().int().min(1).max(100_000_000), maxPaise: z.number().int().min(1).max(1_000_000_000), feeBps: z.number().int().min(0).max(1000) }).partial().strict().optional(),
  restructure: z.object({ enabled: z.boolean(), maxExtraInstalments: z.number().int().min(1).max(36), maxPerLoan: z.number().int().min(1).max(5) }).partial().strict().optional(),
  referralReward: z.object({ enabled: z.boolean(), amountPaise: z.number().int().min(1).max(10_000_000), minPaidInstalments: z.number().int().min(0).max(24), maxPerReferrerPerMonth: z.number().int().min(1).max(100) }).partial().strict().optional(),
  nach: z.object({ maxBounces: z.number().int().min(1).max(10), bounceFeePaise: z.number().int().min(0).max(1_000_000) }).partial().strict().optional(),
  emiDates: z.object({
    monthlyDay: emiDay,
    // two different days, earlier first, roughly half a month apart (10..18 days) so instalments stay evenly spaced
    biweeklyDays: z.tuple([emiDay, emiDay]).refine(([a, b]) => b - a >= 10 && b - a <= 18, { message: 'two days 10 to 18 days apart, earlier first' }),
  }).partial().strict().optional(),
  reason: z.string().trim().min(5).max(300),
}).strict();
const KINDS = Object.keys(POLICY_DEFAULTS);
const merged = (over) => Object.fromEntries(KINDS.map((k) => [k, { ...POLICY_DEFAULTS[k], ...(over?.[k] ?? {}) }]));
const lendingPolicy = async () => merged((await read()).lendingPolicy);

async function setLendingPolicy(adminId, raw) {
  const { reason, ...b } = policyShape.parse(raw);
  const out = await db().runTransaction(async (tx) => {
    const ref = db().doc('app_config/main');
    const cur = (await tx.get(ref)).data() ?? {};
    const next = Object.fromEntries(KINDS.map((k) => [k, { ...(cur.lendingPolicy?.[k] ?? {}), ...(b[k] ?? {}) }]));
    const now = new Date();
    tx.set(ref, { lendingPolicy: next, updatedAt: now, updatedBy: adminId }, { merge: true });
    tx.create(db().collection('audit_events').doc(), { type: 'lending_policy_set', uid: adminId, meta: { change: b, reason }, at: now });
    return next;
  });
  resetCache();
  return merged(out);
}

module.exports = { setGrievanceOfficer, lendingPolicy, setLendingPolicy, tracked, recordRun, jobHealth, isEnabled, publicConfig, adminConfig: read, setFlag, setMinVersion, resetCache };
