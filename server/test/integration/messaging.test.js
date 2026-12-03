// Messaging (H3–H9): templates, sending rules, delivery tracking, receipts, retries. Run via: npm run test:emu
const crypto = require('node:crypto');
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq } = require('../helpers/emu');
const { FakeProvider, setProvider } = require('../../src/messaging/providers');

const at = (hhmmIst) => { const [h, m] = hhmmIst.split(':').map(Number); return new Date(Date.UTC(2026, 2, 10, 0, h * 60 + m - 330)); };

test('messaging: templates, rules, tracking, receipts, retries', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, db, config } = h;
  const messaging = require('../../src/messaging/messaging.service');
  const A = await admin('admin', `ms-a-${uniq('x')}@loan-test.in`);
  const sup = await admin('support');
  const uw = await admin('underwriter');
  const fake = { sms: new FakeProvider(), email: new FakeProvider(), whatsapp: new FakeProvider(), ivr: new FakeProvider() };
  for (const [c, p] of Object.entries(fake)) setProvider(c, p);
  t.after(() => { for (const c of Object.keys(fake)) setProvider(c, null); });
  const newCustomer = () => customer(uniq('ms'), { email: `${uniq('p')}@example.com` });
  const sentTo = (channel) => fake[channel].sent;

  await t.test('templates: defaults listed, custom ones validated and versioned, preview renders', async () => {
    const list = expect(await api('GET', '/api/admin/message-templates', { token: sup.token }), 200).templates;
    assert.ok(['payment_due_soon', 'payment_received', 'promo_offer'].every((c) => list.some((x) => x.code === c && x.source === 'default')));
    const body = { category: 'payment_reminders', variables: ['amount'], channels: { sms: { en: { body: 'Pay {{amount}} soon' } } }, reason: 'new reminder wording' };
    expect(await api('PUT', '/api/admin/message-templates/custom_reminder', { token: sup.token, body }), 403, 'FORBIDDEN');
    expect(await api('PUT', '/api/admin/message-templates/custom_reminder', { token: uw.token, body }), 403, 'FORBIDDEN');
    expect(await api('PUT', '/api/admin/message-templates/custom_reminder', { token: A.token, body: { ...body, channels: { sms: { en: { body: 'Pay {{amountt}}' } } } } }), 422, 'UNKNOWN_VARIABLE');
    expect(await api('PUT', '/api/admin/message-templates/custom_reminder', { token: A.token, body: { ...body, channels: { email: { en: { body: 'no subject {{amount}}' } } } } }), 422, 'EMAIL_NEEDS_SUBJECT');
    expect(await api('PUT', '/api/admin/message-templates/custom_reminder', { token: A.token, body: { ...body, channels: { sms: { hi: { body: 'सिर्फ हिंदी' } } } } }), 400, 'VALIDATION_ERROR');
    expect(await api('PUT', '/api/admin/message-templates/custom_reminder', { token: A.token, body: { ...body, channels: { push: { en: { body: 'x' } } } } }), 400, 'VALIDATION_ERROR');
    assert.equal(expect(await api('PUT', '/api/admin/message-templates/custom_reminder', { token: A.token, body }), 200).version, 1);
    const v2 = expect(await api('PUT', '/api/admin/message-templates/custom_reminder', { token: A.token, body: { ...body, channels: { sms: { en: { body: 'Please pay {{amount}}' } } } } }), 200);
    assert.equal(v2.version, 2);
    const p = expect(await api('POST', '/api/admin/message-templates/custom_reminder/preview', { token: sup.token, body: { channel: 'sms', vars: { amount: '₹500' } } }), 200);
    assert.equal(p.body, 'Please pay ₹500');
    expect(await api('POST', '/api/admin/message-templates/custom_reminder/preview', { token: sup.token, body: { channel: 'sms' } }), 422, 'MISSING_VARIABLE');
    expect(await api('GET', '/api/admin/message-templates/nope_nope', { token: sup.token }), 404, 'UNKNOWN_TEMPLATE');
    assert.equal((await db().collection('audit_events').where('type', '==', 'message_template_set').get()).size >= 2, true);
  });

  await t.test('send: transactional goes to every channel, tracked with masked contact and no variables exposed', async () => {
    const c = await newCustomer();
    expect(await api('POST', '/api/admin/messages/send', { token: sup.token, body: { uid: c.uid, code: 'payment_received', vars: { amount: '₹500', receiptNo: 'R1' } } }), 403, 'FORBIDDEN');
    const out = expect(await api('POST', '/api/admin/messages/send', { token: A.token, body: { uid: c.uid, code: 'payment_received', vars: { amount: '₹500', receiptNo: 'RCPT-1' } } }), 201);
    assert.deepEqual(out.results.map((r) => [r.channel, r.status]).sort(), [['email', 'sent'], ['sms', 'sent']]);
    assert.match(sentTo('sms').at(-1).body, /₹500.*RCPT-1/);
    assert.ok(sentTo('email').at(-1).subject.includes('RCPT-1'));
    expect(await api('POST', '/api/admin/messages/send', { token: A.token, body: { uid: c.uid, code: 'payment_received', vars: { amount: '₹500' } } }), 422, 'MISSING_VARIABLE');
    expect(await api('POST', '/api/admin/messages/send', { token: A.token, body: { uid: 'nobody-here-x', code: 'payment_received', vars: { amount: 'a', receiptNo: 'b' } } }), 404, 'NOT_FOUND');
    const list = expect(await api('GET', `/api/admin/message-deliveries?uid=${c.uid}`, { token: sup.token }), 200).deliveries;
    assert.equal(list.length, 2);
    const user = (await db().doc(`users/${c.uid}`).get()).data();
    const text = JSON.stringify(list);
    assert.ok(!text.includes(user.phone) && !text.includes(user.email) && !text.includes('RCPT-1'), 'no raw contact details or message variables in the admin view');
    assert.ok(list.every((m) => m.status === 'sent' && m.providerId && m.history.length === 2));
    assert.equal(expect(await api('GET', `/api/admin/message-deliveries?uid=${c.uid}&channel=sms`, { token: sup.token }), 200).deliveries.length, 1);
    const stats = expect(await api('GET', '/api/admin/message-deliveries/stats?days=1', { token: sup.token }), 200);
    assert.ok(stats.byChannel.sms.sent >= 1);
  });

  await t.test('send is idempotent per ref: a job that runs twice messages once', async () => {
    const c = await newCustomer();
    const before = sentTo('sms').length;
    const one = await messaging.send(c.uid, 'payment_due_soon', { amount: '₹100', dueDate: '2026-04-01' }, { ref: 'loan1:2026-04-01', channels: ['sms'] });
    const two = await messaging.send(c.uid, 'payment_due_soon', { amount: '₹100', dueDate: '2026-04-01' }, { ref: 'loan1:2026-04-01', channels: ['sms'] });
    assert.equal(one[0].msgId, two[0].msgId);
    assert.equal(two[0].duplicate, true);
    assert.equal(sentTo('sms').length, before + 1);
  });

  await t.test('preferences, DND, promotional hours and quiet hours decide what is sent', async () => {
    const c = await newCustomer();
    const go = (code, vars, opts) => messaging.send(c.uid, code, vars, opts).then((r) => Object.fromEntries(r.map((x) => [x.channel, x.reason ?? x.status])));
    // defaults: offers are off
    assert.deepEqual(await go('promo_offer', { offer: '10% off' }, { now: at('12:00') }), { sms: 'CATEGORY_OFF', whatsapp: 'CHANNEL_OFF', email: 'CATEGORY_OFF' });
    expect(await api('PUT', '/api/me/preferences', { token: c.token, body: { categories: { offers: true }, channels: { whatsapp: true } } }), 200);
    assert.deepEqual(await go('promo_offer', { offer: '10% off' }, { now: at('12:00') }), { sms: 'sent', whatsapp: 'sent', email: 'sent' });
    assert.deepEqual(await go('promo_offer', { offer: '10% off' }, { now: at('22:00') }), { sms: 'OUTSIDE_PROMO_HOURS', whatsapp: 'OUTSIDE_PROMO_HOURS', email: 'sent' });
    // DND
    assert.deepEqual(expect(await api('GET', '/api/me/dnd', { token: c.token }), 200), { enabled: false });
    expect(await api('PUT', '/api/me/dnd', { token: c.token, body: { enabled: 'yes' } }), 400, 'VALIDATION_ERROR');
    expect(await api('PUT', '/api/me/dnd', { token: c.token, body: { enabled: true } }), 200);
    assert.deepEqual(await go('promo_offer', { offer: '10% off' }, { now: at('12:00') }), { sms: 'DND', whatsapp: 'DND', email: 'DND' });
    assert.deepEqual(await go('payment_received', { amount: '₹1', receiptNo: 'R9' }, { now: at('23:30') }), { sms: 'sent', email: 'sent' }, 'DND never blocks transactional messages');
    // quiet hours hold reminders at night (text channels only)
    expect(await api('PUT', '/api/me/preferences', { token: c.token, body: { quietHours: { enabled: true, start: '21:00', end: '08:00' } } }), 200);
    assert.deepEqual(await go('payment_due_soon', { amount: '₹1', dueDate: 'x' }, { now: at('23:00') }), { sms: 'QUIET_HOURS', whatsapp: 'QUIET_HOURS', email: 'sent', ivr: 'QUIET_HOURS' });
    // a channel switched off blocks reminders but not receipts
    expect(await api('PUT', '/api/me/preferences', { token: c.token, body: { channels: { sms: false } } }), 200);
    assert.equal((await go('payment_due_soon', { amount: '₹1', dueDate: 'x' }, { now: at('12:00') })).sms, 'CHANNEL_OFF');
    assert.equal((await go('payment_received', { amount: '₹1', receiptNo: 'R10' }, { now: at('12:00') })).sms, 'sent');
    assert.ok((await db().collection('audit_events').where('type', '==', 'dnd_set').where('uid', '==', c.uid).get()).size === 1);
    // a customer with no email gets no email, and the record says why
    const noMail = await customer(uniq('ms'));
    assert.equal((await messaging.send(noMail.uid, 'payment_received', { amount: '₹1', receiptNo: 'R11' })).find((r) => r.channel === 'email').reason, 'NO_CONTACT');
  });

  await t.test('failures are recorded; transient ones are retried once, later', async () => {
    const c = await newCustomer();
    fake.sms.failWith = { code: 'TIMEOUT', transient: true };
    const [r] = await messaging.send(c.uid, 'late_fee_applied', { amount: '₹250' });
    assert.equal(r.status, 'failed');
    const doc = () => db().doc(`message_deliveries/${r.msgId}`).get().then((s) => s.data());
    assert.deepEqual([(await doc()).retryable, (await doc()).reason, (await doc()).attempts], [true, 'TIMEOUT', 1]);
    fake.sms.failWith = null;
    assert.equal(await messaging.retryFailed(new Date()), 0, 'too soon: 15 minutes apart');
    assert.ok((await messaging.retryFailed(new Date(Date.now() + 20 * 60e3))) >= 1);
    assert.deepEqual([(await doc()).status, (await doc()).attempts, (await doc()).retryable], ['sent', 2, false]);
    // a permanent failure is not retried
    fake.sms.failWith = { code: 'INVALID_NUMBER' };
    const [p] = await messaging.send(c.uid, 'late_fee_applied', { amount: '₹250' });
    fake.sms.failWith = null;
    assert.equal((await db().doc(`message_deliveries/${p.msgId}`).get()).data().retryable, false);
    // no vendor connected → the channel is off: recorded as suppressed (honest, not "sent"), never attempted or retried
    setProvider('ivr', null);
    const ivr = await messaging.send(c.uid, 'payment_due_soon', { amount: '₹1', dueDate: 'x' }, { channels: ['ivr'] });
    assert.deepEqual([ivr[0].status, ivr[0].reason], ['suppressed', 'CHANNEL_NOT_CONFIGURED']);
    const rec = (await db().doc(`message_deliveries/${ivr[0].msgId}`).get()).data();
    assert.deepEqual([rec.status, rec.reason, rec.attempts, rec.retryable], ['suppressed', 'CHANNEL_NOT_CONFIGURED', 0, false]);
    setProvider('ivr', fake.ivr);
  });

  await t.test('delivery receipts: signed, forward-only, unknown ids ignored', async () => {
    const c = await newCustomer();
    const [r] = await messaging.send(c.uid, 'loan_disbursed', { amount: '₹9,450' }, { channels: ['sms'] });
    const providerId = (await db().doc(`message_deliveries/${r.msgId}`).get()).data().providerId;
    const post = (payload, secret = config.messagingWebhookSecret) => {
      const raw = JSON.stringify(payload);
      return fetch(`${h.base}/api/messaging/receipts`, { method: 'POST', headers: { 'Content-Type': 'application/json', 'x-signature': crypto.createHmac('sha256', secret ?? 'x').update(raw).digest('hex') }, body: raw }).then(async (res) => ({ status: res.status, body: await res.json() }));
    };
    assert.equal((await post({ events: [] })).status, 404, 'off until a secret is configured');
    config.messagingWebhookSecret = 'receipt-secret-0123456789';
    t.after(() => { config.messagingWebhookSecret = undefined; });
    assert.equal((await post({ events: [{ providerId, status: 'delivered' }] }, 'wrong-secret-0123456789')).status, 401);
    assert.deepEqual((await post({ events: [{ providerId, status: 'delivered' }, { providerId: 'unknown_id_1', status: 'delivered' }, { junk: true }] })).body, { applied: 1, ignored: 2 });
    const status = async () => (await db().doc(`message_deliveries/${r.msgId}`).get()).data().status;
    assert.equal(await status(), 'delivered');
    assert.deepEqual((await post({ events: [{ providerId, status: 'failed', reason: 'LATE' }] })).body, { applied: 0, ignored: 1 });
    assert.deepEqual((await post({ events: [{ providerId, status: 'read' }] })).body, { applied: 1, ignored: 0 });
    assert.equal(await status(), 'read');
    // failure receipts: sent → failed
    const [r2] = await messaging.send(c.uid, 'loan_disbursed', { amount: '₹1' }, { channels: ['sms'] });
    const pid2 = (await db().doc(`message_deliveries/${r2.msgId}`).get()).data().providerId;
    await post({ events: [{ providerId: pid2, status: 'failed', reason: 'HANDSET_OFF' }] });
    assert.deepEqual([(await db().doc(`message_deliveries/${r2.msgId}`).get()).data().status, (await db().doc(`message_deliveries/${r2.msgId}`).get()).data().reason], ['failed', 'HANDSET_OFF']);
  });
});
