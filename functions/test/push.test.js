// Push delivery (Phase 3 M9). Pure parts run anywhere; delivery runs against the Firestore emulator:
//   npm run test:emu   (from functions/)
const test = require('node:test');
const assert = require('node:assert');
const crypto = require('node:crypto');
const { deliver, buildMessage, audienceOf, TITLES, TITLES_HI, inQuietHours, suppressedBy } = require('../src/push');

const EMU = !!process.env.FIRESTORE_EMULATOR_HOST;
const PRIVATE = ['Priya', '9876501234', '₹', 'ln_secret_text'];

test('messages are PII-free: generic title and body, never the stored texts', () => {
  const n = { type: 'payment_received', requestId: 'ln_0123456789abcdef01234567', title: 'Priya paid ₹2,166.67', body: 'Call 9876501234 ln_secret_text' };
  const m = buildMessage('customer', 'nid123', n);
  const s = JSON.stringify(m);
  for (const p of PRIVATE) assert.ok(!s.includes(p), `push must not contain ${p}`);
  assert.deepEqual(m.notification, { title: TITLES.payment_received, body: 'Open SpeedMoney Plus to see the details.' });
  assert.deepEqual(m.data, { type: 'payment_received', requestId: n.requestId, notificationId: 'nid123', link: `/loans/${n.requestId}` });
  for (const v of Object.values(m.data)) assert.equal(typeof v, 'string', 'FCM data values must be strings');
});

test('deep links per audience; odd ids never reach a link; unknown types use the fallback', () => {
  const ln = 'ln_0123456789abcdef01234567';
  assert.equal(buildMessage('agent', 'x', { type: 'payment_overdue', requestId: ln }).data.link, `/loans/${ln}`);
  assert.equal(buildMessage('agent', 'x', { type: 'loan_unassigned', requestId: ln }).data.link, '/notifications');
  assert.equal(buildMessage('admin', 'x', { type: 'loan_submitted', requestId: ln }).data.link, `/admin/loans/${ln}`);
  assert.equal(buildMessage('admin', 'x', { type: 'profile_edit_requested', requestId: 'req_abc' }).data.link, '/admin/requests/req_abc');
  assert.equal(buildMessage('customer', 'x', { type: 'account_suspended', requestId: 'u1' }).data.link, '/profile');
  const odd = buildMessage('customer', 'x', { type: 'loan_closed', requestId: '../../evil?x=1' });
  assert.deepEqual([odd.data.requestId, odd.data.link], ['', '/notifications']);
  assert.equal(buildMessage('customer', 'x', { type: 'brand_new_type' }).notification.title, 'SpeedMoney Plus update');
});

test('quiet hours (IST, wrapping midnight) and reminder suppression', () => {
  const q = { enabled: true, start: '22:00', end: '07:00' };
  const at = (h, m = 0) => new Date(Date.UTC(2026, 0, 1, h, m) - 5.5 * 3600e3); // h:m IST
  assert.ok(inQuietHours(q, at(23))); assert.ok(inQuietHours(q, at(6, 59)));
  assert.ok(!inQuietHours(q, at(7))); assert.ok(!inQuietHours(q, at(12)));
  assert.ok(!inQuietHours({ ...q, enabled: false }, at(23)));
  assert.equal(suppressedBy({ channels: { push: false } }, 'payment_due_soon', at(12)), 'push_off');
  assert.equal(suppressedBy({ categories: { payment_reminders: false } }, 'payment_due_soon', at(12)), 'reminders_off');
  assert.equal(suppressedBy({ quietHours: q }, 'payment_due_soon', at(23)), 'quiet_hours');
  assert.equal(suppressedBy({ channels: { push: false }, quietHours: q }, 'payment_received', at(23)), null, 'transactional always delivered');
  assert.equal(suppressedBy(undefined, 'payment_due_soon', at(12)), null);
});

test('Hindi titles for customers who chose hi; still PII-free', () => {
  const m = buildMessage('customer', 'n', { type: 'payment_due_soon', requestId: 'ln_0123456789abcdef01234567' }, 'hi');
  assert.equal(m.notification.title, TITLES_HI.payment_due_soon);
  assert.equal(buildMessage('agent', 'n', { type: 'payment_due_soon' }, 'hi').notification.title, TITLES.payment_due_soon);
});

test('only notification documents are delivered', () => {
  assert.deepEqual(audienceOf('users/u1/notifications/n1'), { kind: 'customer', ownerId: 'u1', notificationId: 'n1' });
  assert.deepEqual(audienceOf('agents/a1/notifications/n1'), { kind: 'agent', ownerId: 'a1', notificationId: 'n1' });
  assert.deepEqual(audienceOf('admin_inbox/n1'), { kind: 'admin', notificationId: 'n1' });
  for (const p of ['users/u1', 'users/u1/fcm_tokens/t', 'loans/l1', 'admins/a/notifications/n']) assert.equal(audienceOf(p), null);
});

test('delivery against Firestore', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const { initializeApp } = require('firebase-admin/app');
  const { getFirestore } = require('firebase-admin/firestore');
  initializeApp({ projectId: 'demo-speedmoney' });
  const db = getFirestore();
  const id = () => crypto.randomBytes(8).toString('hex');
  const token = (tag) => `tok-${tag}-${crypto.randomBytes(16).toString('hex')}`;
  const addToken = (ownerPath, tok) => db.doc(`${ownerPath}/fcm_tokens/${crypto.createHash('sha256').update(tok).digest('hex').slice(0, 40)}`).set({ token: tok, platform: 'android' });

  // A fake FCM: records every call; tokens containing "dead" are reported as unregistered.
  const fake = () => {
    const calls = [];
    return {
      calls,
      sendEachForMulticast: async (m) => {
        calls.push(m);
        return { responses: m.tokens.map((tk) => (tk.includes('dead') ? { success: false, error: { code: 'messaging/registration-token-not-registered' } } : { success: true })) };
      },
    };
  };
  const notification = { type: 'payment_received', requestId: 'ln_0123456789abcdef01234567', title: 'Payment received', body: 'We received your payment.' };

  await t.test('customer: every device once; dead tokens deleted; a second trigger is a no-op', async () => {
    const uid = `u${id()}`;
    await db.doc(`users/${uid}`).set({ uid, accountStatus: 'active' });
    const good = token('good'); const dead = token('dead');
    await addToken(`users/${uid}`, good); await addToken(`users/${uid}`, dead);
    const path = `users/${uid}/notifications/${id()}`;
    const fcm = fake();
    const out = await deliver({ db, messaging: fcm, path, data: notification });
    assert.deepEqual(out, { status: 'sent', recipients: 2, sent: 1, failed: 1, pruned: 1 });
    assert.deepEqual(fcm.calls[0].tokens.sort(), [dead, good].sort());
    assert.deepEqual((await db.collection(`users/${uid}/fcm_tokens`).get()).docs.map((d) => d.data().token), [good], 'the dead token is gone');
    assert.deepEqual(await deliver({ db, messaging: fcm, path, data: notification }), { skipped: 'duplicate' });
    assert.equal(fcm.calls.length, 1, 'never pushed twice');
  });

  await t.test('archived / erased customers and suspended agents get nothing; no tokens is fine', async () => {
    const fcm = fake();
    for (const accountStatus of ['archived', 'erased']) {
      const uid = `u${id()}`;
      await db.doc(`users/${uid}`).set({ uid, accountStatus });
      await addToken(`users/${uid}`, token(accountStatus));
      assert.equal((await deliver({ db, messaging: fcm, path: `users/${uid}/notifications/${id()}`, data: notification })).recipients, 0, accountStatus);
    }
    const agentId = `agt_${id()}`;
    await db.doc(`agents/${agentId}`).set({ agentId, status: 'suspended' });
    await addToken(`agents/${agentId}`, token('y'));
    assert.equal((await deliver({ db, messaging: fcm, path: `agents/${agentId}/notifications/${id()}`, data: notification })).recipients, 0);
    await db.doc(`agents/${agentId}`).update({ status: 'active' });
    assert.equal((await deliver({ db, messaging: fcm, path: `agents/${agentId}/notifications/${id()}`, data: notification })).sent, 1);
    const lonely = `u${id()}`;
    await db.doc(`users/${lonely}`).set({ uid: lonely, accountStatus: 'active' });
    assert.equal((await deliver({ db, messaging: fcm, path: `users/${lonely}/notifications/${id()}`, data: notification })).recipients, 0);
    assert.equal(fcm.calls.length, 1, 'FCM is called only when there is someone to reach');
  });

  await t.test('admin inbox: the devices of every ACTIVE admin', async () => {
    const on = `adm_${id()}`; const off = `adm_${id()}`;
    await db.doc(`admins/${on}`).set({ adminId: on, status: 'active' });
    await db.doc(`admins/${off}`).set({ adminId: off, status: 'suspended' });
    const tOn = token('on'); const tOff = token('off');
    await addToken(`admins/${on}`, tOn); await addToken(`admins/${off}`, tOff);
    const fcm = fake();
    await deliver({ db, messaging: fcm, path: `admin_inbox/${id()}`, data: { type: 'loan_submitted', requestId: notification.requestId } });
    const sentTo = fcm.calls.flatMap((c) => c.tokens);
    assert.ok(sentTo.includes(tOn));
    assert.ok(!sentTo.includes(tOff), 'suspended admins get nothing');
  });

  await t.test('a failed send releases the receipt so the retry can deliver', async () => {
    const uid = `u${id()}`;
    await db.doc(`users/${uid}`).set({ uid, accountStatus: 'active' });
    await addToken(`users/${uid}`, token('r'));
    const path = `users/${uid}/notifications/${id()}`;
    const broken = { sendEachForMulticast: async () => { throw new Error('fcm unavailable'); } };
    await assert.rejects(deliver({ db, messaging: broken, path, data: notification }), /fcm unavailable/);
    assert.equal((await deliver({ db, messaging: fake(), path, data: notification })).sent, 1);
  });

  await t.test('reminders respect preferences; transactional pushes do not', async () => {
    const uid = `u${id()}`;
    await db.doc(`users/${uid}`).set({ uid, accountStatus: 'active' });
    await db.doc(`user_prefs/${uid}`).set({ channels: { push: false } });
    await addToken(`users/${uid}`, token('p'));
    const fcm = fake();
    const due = await deliver({ db, messaging: fcm, path: `users/${uid}/notifications/${id()}`, data: { type: 'payment_due_soon', requestId: notification.requestId } });
    assert.deepEqual([due.status, due.reason, fcm.calls.length], ['suppressed', 'push_off', 0]);
    const paid = await deliver({ db, messaging: fcm, path: `users/${uid}/notifications/${id()}`, data: notification });
    assert.equal(paid.sent, 1);
  });
});
