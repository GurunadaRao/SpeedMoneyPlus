// Scheduled housekeeping (report §7.2, §12). Every job is idempotent (re-checks state inside its
// transaction), so running on several instances at once is safe. Enabled via ENABLE_JOBS=true.
// ponytail: in-process setInterval; move to Cloud Scheduler/Functions if instances must not overlap.
const { auth, db, FieldValue } = require('../config/firebase');
const config = require('../config');
const { inDays } = require('../lib/ttl');
const { audit } = require('../lib/audit');
const { notifyCustomer } = require('../lib/notify');
const { ms } = require('../profile/profile.lock.policy');
const ops = require('../ops/ops.service');

const loanJobs = require('../loans/jobs');
const { reconcilePayments } = require('../loans/payments.service');
const { applyLateFees } = require('../loans/adjustments.service');
const { grievanceSlaScan } = require('../compliance/compliance.service');
const { settlePromises } = require('../loans/fieldops.service');
const accounting = require('../accounting/accounting.service');
const messaging = require('../messaging/messaging.service');
const rewards = require('../loans/rewards.service');
const mandates = require('../loans/mandate.service');

const BATCH = 200;
const reqs = () => db().collection('profile_edit_requests');

// approved + window passed → expired; clears the lock's activeGrant (profile re-locks).
async function expireGrants(now = new Date()) {
  const snap = await reqs().where('status', '==', 'approved').where('accessGrantedUntil', '<', now).limit(BATCH).get();
  let n = 0;
  for (const d of snap.docs) {
    n += await db().runTransaction(async (tx) => {
      const [s, l] = await Promise.all([tx.get(d.ref), tx.get(db().doc(`profile_edit_locks/${d.data().uid}`))]);
      const r = s.data();
      if (r.status !== 'approved' || ms(r.accessGrantedUntil) >= now.getTime()) return 0;
      tx.update(d.ref, { status: 'expired', updatedAt: now, purgeAt: inDays(config.policy.requestRetentionDays, now) });
      if (l.exists && l.data().activeGrant?.requestId === d.id) tx.update(l.ref, { activeGrant: FieldValue.delete() });
      audit(tx, { type: 'profile_edit_expired', uid: r.uid, meta: { requestId: d.id } });
      notifyCustomer(tx, r.uid, { type: 'profile_edit_expired', requestId: d.id, title: 'Profile edit window ended', body: 'Your profile is locked again.' });
      return 1;
    });
  }
  return n;
}

// pending for > 30 days → expired.
async function expireStalePending(now = new Date()) {
  const snap = await reqs().where('status', '==', 'pending').where('expiresAt', '<', now).limit(BATCH).get();
  let n = 0;
  for (const d of snap.docs) {
    n += await db().runTransaction(async (tx) => {
      const s = await tx.get(d.ref);
      if (s.data().status !== 'pending') return 0;
      tx.update(d.ref, { status: 'expired', updatedAt: now, purgeAt: inDays(config.policy.requestRetentionDays, now) });
      audit(tx, { type: 'profile_edit_expired', uid: s.data().uid, meta: { requestId: d.id, reason: 'stale_pending' } });
      return 1;
    });
  }
  return n;
}

// Unfinished onboarding past expiresAt (7d): release the phone/email so the person can start over,
// delete the Firebase Auth user, keep users/session docs marked `abandoned` (decision #4: soft-delete).
async function abandonSessions(now = new Date()) {
  const snap = await db().collection('onboarding_sessions').where('expiresAt', '<', now).limit(100).get();
  let n = 0;
  for (const d of snap.docs) {
    const { uid, state } = d.data();
    if (state === 'completed' || state === 'abandoned') continue;
    // Auth user first: if this fails the index entries stay, so the phone isn't left half-released.
    await auth().deleteUser(uid).catch((e) => {
      if (e.code !== 'auth/user-not-found') throw e;
    });
    n += await db().runTransaction(async (tx) => {
      const [s, u] = await Promise.all([tx.get(d.ref), tx.get(db().doc(`users/${uid}`))]);
      const sess = s.data();
      if (sess.state === 'completed' || sess.state === 'abandoned') return 0;
      const idx = [db().doc(`phone_index/${sess.phone}`), ...(sess.email ? [db().doc(`email_index/${sess.email}`)] : [])];
      const idxSnaps = await Promise.all(idx.map((r) => tx.get(r)));
      idxSnaps.forEach((i) => i.exists && i.data().uid === uid && tx.delete(i.ref));
      tx.update(d.ref, {
        state: 'abandoned', abandonedAt: now, expiresAt: null, purgeAt: inDays(config.policy.sessionRetentionDays, now),
        version: sess.version + 1, updatedAt: now,
      });
      if (u.exists) tx.update(u.ref, { accountStatus: 'abandoned', updatedAt: now });
      audit(tx, { type: 'onboarding_abandoned', uid, meta: { from: sess.state } });
      return 1;
    });
  }
  return n;
}

const HOUR = 3600e3;
const JOBS = [
  ['expireGrants', 15 * 60e3, expireGrants],
  ['expireStalePending', 24 * HOUR, expireStalePending],
  ['abandonSessions', 24 * HOUR, abandonSessions],
  // loan lifecycle
  ['markOverdue', HOUR, loanJobs.markOverdue],
  ['dueSoonScan', HOUR, loanJobs.dueSoonScan],
  ['reviewSlaScan', HOUR, loanJobs.reviewSlaScan],
  ['purgeFiles', 15 * 60e3, loanJobs.purgeFiles],
  ['purgePii', 24 * HOUR, loanJobs.purgePii],
  ['applyLateFees', 24 * HOUR, applyLateFees],
  ['grievanceSlaScan', HOUR, grievanceSlaScan],
  ['settlePromises', 6 * HOUR, settlePromises],
  ['accountingSnapshot', 24 * HOUR, () => accounting.snapshot()],
  ['reconcilePayments', 24 * HOUR, reconcilePayments], // missed webhooks + gateway cross-check
  ['retryMessages', 15 * 60e3, messaging.retryFailed],
  ['accrueReferralRewards', 24 * HOUR, rewards.accrue],
  ['presentDueDebits', 6 * HOUR, mandates.presentDueDebits],
];

function start() {
  for (const [name, every, fn] of JOBS) {
    let running = false;
    const run = async () => {
      if (running) return;
      running = true;
      try {
        const n = await ops.tracked(name, fn);
        if (n) console.log(`[job] ${name}: ${n}`);
      } catch (e) {
        console.error(`[job] ${name} failed`, e);
      } finally {
        running = false;
      }
    };
    setInterval(run, every).unref();
    setTimeout(run, 10e3).unref();
  }
}

const names = JOBS.map(([name]) => name);
const run = (name) => ops.tracked(name, JOBS.find(([n]) => n === name)[2]);
const schedule = JOBS.map(([name, every]) => [name, every]);

module.exports = { start, run, names, schedule, applyLateFees, grievanceSlaScan, settlePromises, expireGrants, expireStalePending, abandonSessions, reconcilePayments, ...loanJobs };
