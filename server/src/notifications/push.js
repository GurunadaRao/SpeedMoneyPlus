// Push delivery for in-app notifications (Phase 3 M9). The API server writes every notification inside the business
// transaction; deliver() runs once that write is COMMITTED, called by the API server's listener
// (server/src/notifications/pushDelivery.js) and/or the Cloud Functions (functions/index.js). So a retried transaction
// never pushes twice, and a rolled-back one never pushes at all.
// Two identical copies, because each package deploys on its own: server/src/notifications/push.js and
// functions/src/push.js. Change both (server/test/integration/pushDelivery.test.js fails when they differ).
//   - PII-free: the push carries a generic title per type, one generic body and a deep link. The full text stays in
//     the in-app inbox, which the app opens from the link.
//   - Once per notification: push_receipts/{hash(path)} is created before sending (create fails if it exists). If
//     sending throws, the receipt is removed so a retry can try again.
//   - Dead tokens (uninstalled app, expired token) reported by FCM are deleted.
//   - Nothing is sent to archived (or legacy erased) customers or to suspended agents/admins.
const crypto = require('node:crypto');

const DEAD_TOKEN = new Set(['messaging/registration-token-not-registered', 'messaging/invalid-registration-token']);
const BODY = 'Open SpeedMoney Plus to see the details.';
const RECEIPT_DAYS = 30;
const SAFE_ID = /^[A-Za-z0-9_-]{1,64}$/;

// Generic push titles. Unknown types still push, with the fallback title.
const TITLES = {
  loan_submitted: 'Loan application update', loan_returned: 'Action needed on your application', loan_approved: 'Loan application update',
  loan_rejected: 'Loan application update', bank_verified: 'Loan application update', esign_completed: 'Loan agreement update',
  disbursement_started: 'Loan payout update', loan_disbursed: 'Loan payout update', payment_due_soon: 'Instalment reminder',
  payment_overdue: 'Instalment overdue', payment_received: 'Payment update', payment_reversed: 'Payment update',
  instalment_carried_forward: 'Instalment update', loan_closed: 'Loan update', account_suspended: 'Account update',
  account_reactivated: 'Account update', profile_edit_approved: 'Profile update', profile_edit_rejected: 'Profile update',
  profile_edit_expired: 'Profile update', loan_assigned: 'New customer assigned', loan_unassigned: 'Collections list update',
  kyc_submitted: 'Loan needs review', bank_submitted: 'Loan needs review', loan_resubmitted: 'Loan needs review',
  review_sla_breached: 'Review overdue', payment_needs_review: 'Payment needs review', file_purge_failed: 'System alert',
  profile_edit_requested: 'Profile change request', agent_collection: 'Collection recorded',
  grievance_update: 'Update on your grievance', grievance_filed: 'New grievance', grievance_sla_breached: 'Grievance overdue',
  late_fee_applied: 'Late fee update', loan_adjusted: 'Loan update', adjustment_requested: 'Approval needed', data_request: 'Data request',
};
const FALLBACK_TITLE = 'SpeedMoney Plus update';

// Hindi titles for the customer app (language preference "hi"). Other languages fall back to English until translated.
const TITLES_HI = {
  payment_due_soon: 'किस्त की याद', payment_overdue: 'किस्त बकाया है', payment_received: 'भुगतान अपडेट', payment_reversed: 'भुगतान अपडेट',
  loan_approved: 'लोन आवेदन अपडेट', loan_rejected: 'लोन आवेदन अपडेट', loan_disbursed: 'लोन भुगतान अपडेट', loan_closed: 'लोन अपडेट',
  loan_returned: 'आपके आवेदन पर कार्रवाई ज़रूरी', late_fee_applied: 'लेट फीस अपडेट', grievance_update: 'आपकी शिकायत पर अपडेट',
};
const FALLBACK_TITLE_HI = 'SpeedMoney Plus अपडेट';
const BODY_HI = 'विवरण देखने के लिए SpeedMoney Plus खोलें।';

// Reminders a customer can switch off (or defer with quiet hours). Everything else is transactional and always delivered.
const REMINDER_TYPES = new Set(['payment_due_soon']);

// "HH:MM" window in India time; may wrap midnight (22:00 to 07:00).
function inQuietHours(q, now) {
  if (!q?.enabled || !q.start || !q.end) return false;
  const ist = new Date(now.getTime() + 5.5 * 3600e3);
  const cur = ist.getUTCHours() * 60 + ist.getUTCMinutes();
  const [sh, sm] = q.start.split(':').map(Number);
  const [eh, em] = q.end.split(':').map(Number);
  const s = sh * 60 + sm;
  const e = eh * 60 + em;
  return s <= e ? cur >= s && cur < e : cur >= s || cur < e;
}

function suppressedBy(prefs, type, now) {
  if (!REMINDER_TYPES.has(type)) return null;
  if (prefs?.channels?.push === false) return 'push_off';
  if (prefs?.categories?.payment_reminders === false) return 'reminders_off';
  if (inQuietHours(prefs?.quietHours, now)) return 'quiet_hours';
  return null;
}

const AUDIENCES = [
  { kind: 'customer', re: /^users\/([^/]+)\/notifications\/([^/]+)$/ },
  { kind: 'agent', re: /^agents\/([^/]+)\/notifications\/([^/]+)$/ },
  { kind: 'admin', re: /^admin_inbox\/([^/]+)$/ },
];

function audienceOf(path) {
  for (const a of AUDIENCES) {
    const m = a.re.exec(path);
    if (m) return a.kind === 'admin' ? { kind: 'admin', notificationId: m[1] } : { kind: a.kind, ownerId: m[1], notificationId: m[2] };
  }
  return null;
}

// Where the app should open. Only ids that look like ids are put in a link.
function linkFor(kind, type, requestId) {
  const id = SAFE_ID.test(requestId || '') ? requestId : null;
  if (kind === 'customer') {
    if (type.startsWith('account_') || type.startsWith('profile_edit_')) return '/profile';
    return id ? `/loans/${id}` : '/notifications';
  }
  if (kind === 'agent') return id && type !== 'loan_unassigned' ? `/loans/${id}` : '/notifications';
  if (type === 'profile_edit_requested' && id) return `/admin/requests/${id}`;
  return id && /^(SML|ln_)/.test(id) ? `/admin/loans/${id}` : '/admin/notifications'; // SML…: loan number; ln_…: older loans
}

// The FCM message, without tokens. Built only from the type, the id and the link: never from the stored texts.
function buildMessage(kind, notificationId, n, language = 'en') {
  const type = typeof n.type === 'string' ? n.type : 'update';
  const requestId = SAFE_ID.test(n.requestId || '') ? n.requestId : '';
  return {
    notification: language === 'hi' && kind === 'customer'
      ? { title: TITLES_HI[type] || FALLBACK_TITLE_HI, body: BODY_HI }
      : { title: TITLES[type] || FALLBACK_TITLE, body: BODY },
    data: { type, requestId, notificationId, link: linkFor(kind, type, n.requestId) },
    android: { priority: 'high', notification: { channelId: 'updates' } },
    apns: { payload: { aps: { sound: 'default' } } },
  };
}

const tokensOf = async (db, ownerPath) => (await db.collection(`${ownerPath}/fcm_tokens`).get()).docs.map((d) => ({ token: d.data().token, ref: d.ref }));

async function recipients(db, aud) {
  if (aud.kind === 'customer') {
    const u = (await db.doc(`users/${aud.ownerId}`).get()).data();
    return !u || ['archived', 'erased'].includes(u.accountStatus) ? [] : tokensOf(db, `users/${aud.ownerId}`);
  }
  if (aud.kind === 'agent') {
    const a = (await db.doc(`agents/${aud.ownerId}`).get()).data();
    return a?.status === 'active' ? tokensOf(db, `agents/${aud.ownerId}`) : [];
  }
  // The admin inbox is shared: every active admin's devices.
  // ponytail: one token read per active admin; fine for a staff of hundreds.
  const admins = await db.collection('admins').where('status', '==', 'active').limit(500).get();
  return (await Promise.all(admins.docs.map((d) => tokensOf(db, `admins/${d.id}`)))).flat();
}

async function deliver({ db, messaging, path, data, now = new Date() }) {
  const aud = audienceOf(path);
  if (!aud || !data) return { skipped: 'not_a_notification' };
  const receipt = db.doc(`push_receipts/${crypto.createHash('sha256').update(path).digest('hex').slice(0, 40)}`);
  try {
    await receipt.create({ path, status: 'sending', createdAt: now, expireAt: new Date(now.getTime() + RECEIPT_DAYS * 864e5) });
  } catch (e) {
    if (e.code === 6) return { skipped: 'duplicate' }; // 6 = ALREADY_EXISTS: this notification was handled already
    throw e;
  }
  try {
    const prefs = aud.kind === 'customer' ? (await db.doc(`user_prefs/${aud.ownerId}`).get()).data() : undefined;
    const why = aud.kind === 'customer' ? suppressedBy(prefs, typeof data.type === 'string' ? data.type : '', now) : null;
    if (why) {
      const out = { status: 'suppressed', reason: why, recipients: 0, sent: 0, failed: 0, pruned: 0 };
      await receipt.update({ ...out, finishedAt: new Date() });
      return out; // still in the in-app inbox
    }
    const all = await recipients(db, aud);
    const byToken = new Map(all.filter((t) => typeof t.token === 'string').map((t) => [t.token, t]));
    const targets = [...byToken.values()];
    const message = buildMessage(aud.kind, aud.notificationId, data, prefs?.language);
    let sent = 0;
    const dead = [];
    for (let i = 0; i < targets.length; i += 500) {
      const chunk = targets.slice(i, i + 500);
      const res = await messaging.sendEachForMulticast({ ...message, tokens: chunk.map((t) => t.token) });
      res.responses.forEach((r, j) => {
        if (r.success) sent += 1;
        else if (DEAD_TOKEN.has(r.error?.code)) dead.push(chunk[j].ref);
      });
    }
    await Promise.all(dead.map((ref) => ref.delete()));
    const out = { status: 'sent', recipients: targets.length, sent, failed: targets.length - sent, pruned: dead.length };
    await receipt.update({ ...out, finishedAt: new Date() });
    return out;
  } catch (e) {
    await receipt.delete().catch(() => {}); // let the retry send it
    throw e;
  }
}

module.exports = { deliver, buildMessage, audienceOf, linkFor, TITLES, TITLES_HI, inQuietHours, suppressedBy };
