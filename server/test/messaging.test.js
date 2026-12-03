// Messaging rules that need no emulator: promotional hours, quiet hours, DND, template rendering.
process.env.NODE_ENV = 'test';
const test = require('node:test');
const assert = require('node:assert');
const { inWindow, suppression } = require('../src/messaging/messaging.service');
const templates = require('../src/messaging/templates');

const at = (hhmmIst) => { const [h, m] = hhmmIst.split(':').map(Number); const t = h * 60 + m - 330; return new Date(Date.UTC(2026, 2, 10, 0, t)); };
const prefs = (over = {}) => ({ channels: { sms: true, email: true, whatsapp: true }, categories: { payment_reminders: true, loan_updates: true, offers: true }, quietHours: { enabled: false, start: '21:00', end: '08:00' }, ...over });
const base = { category: 'offers', channel: 'sms', prefs: prefs(), dnd: false, hasContact: true, now: at('12:00') };

test('clock windows wrap midnight and use the India clock', () => {
  assert.equal(inWindow(at('23:30'), '21:00', '08:00'), true);
  assert.equal(inWindow(at('07:59'), '21:00', '08:00'), true);
  assert.equal(inWindow(at('08:00'), '21:00', '08:00'), false);
  assert.equal(inWindow(at('12:00'), '09:00', '21:00'), true);
});

test('who may be messaged, and when', () => {
  assert.equal(suppression(base), null);
  assert.equal(suppression({ ...base, hasContact: false }), 'NO_CONTACT');
  assert.equal(suppression({ ...base, dnd: true }), 'DND');
  assert.equal(suppression({ ...base, dnd: true, channel: 'email' }), 'DND');
  assert.equal(suppression({ ...base, now: at('21:30') }), 'OUTSIDE_PROMO_HOURS');
  assert.equal(suppression({ ...base, now: at('21:30'), channel: 'email' }), null, 'email is not held back by the clock');
  assert.equal(suppression({ ...base, prefs: prefs({ categories: { offers: false } }) }), 'CATEGORY_OFF');
  assert.equal(suppression({ ...base, prefs: prefs({ channels: { sms: false } }) }), 'CHANNEL_OFF');
  assert.equal(suppression({ ...base, category: 'payment_reminders', now: at('22:00'), prefs: prefs({ quietHours: { enabled: true, start: '21:00', end: '08:00' } }) }), 'QUIET_HOURS');
  assert.equal(suppression({ ...base, category: 'payment_reminders', now: at('22:00') }), null, 'reminders are fine at night unless the customer set quiet hours');
});

test('transactional messages ignore preferences, DND and the clock', () => {
  const t = { ...base, category: 'transactional', dnd: true, now: at('23:59'), prefs: prefs({ channels: { sms: false }, categories: {}, quietHours: { enabled: true, start: '00:00', end: '23:59' } }) };
  assert.equal(suppression(t), null);
  assert.equal(suppression({ ...t, hasContact: false }), 'NO_CONTACT');
});

test('rendering: language fallback, no missing variables, no line breaks smuggled in', () => {
  const tpl = { variables: ['amount', 'dueDate'], channels: templates.DEFAULTS.payment_due_soon.channels };
  assert.match(templates.render(tpl, 'sms', 'hi', { amount: '₹1,000', dueDate: '2026-04-01' }).body, /₹1,000/);
  assert.equal(templates.render(tpl, 'sms', 'ta', { amount: 'a', dueDate: 'b' }).language, 'en', 'no Tamil text: falls back to English');
  assert.throws(() => templates.render(tpl, 'sms', 'en', { amount: 'a' }), { code: 'MISSING_VARIABLE' });
  assert.throws(() => templates.render(tpl, 'sms', 'en', { amount: 'a', dueDate: 'b' }) && templates.render({ ...tpl, channels: {} }, 'sms', 'en', {}), { code: 'CHANNEL_NOT_IN_TEMPLATE' });
  assert.ok(!/\n/.test(templates.render(tpl, 'sms', 'en', { amount: 'a\nINJECTED', dueDate: 'b' }).body));
  const email = templates.render(tpl, 'email', 'en', { amount: 'a', dueDate: 'b' });
  assert.ok(email.subject.includes('b'));
});
