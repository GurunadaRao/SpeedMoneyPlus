const test = require('node:test');
const assert = require('node:assert');
const p = require('../src/profile/profile.lock.policy');
const { patchSchema } = require('../src/profile/profile.service');

const code = (c) => ({ code: c });

test('reason validation (report §7.4)', () => {
  assert.throws(() => p.validateReason(undefined), code('REASON_REQUIRED'));
  assert.throws(() => p.validateReason('   '), code('REASON_REQUIRED'));
  assert.throws(() => p.validateReason('too short'), code('REASON_TOO_SHORT'));
  assert.throws(() => p.validateReason('see https://evil.example for details'), code('REASON_INVALID'));
  assert.throws(() => p.validateReason('<b>bold reason text</b>'), code('REASON_INVALID'));
  assert.throws(() => p.validateReason('x'.repeat(301)), code('REASON_INVALID'));
  assert.equal(p.validateReason('  DOB was entered wrongly  '), 'DOB was entered wrongly');
});

test('decision note: required on reject only', () => {
  assert.throws(() => p.validateNote('', { required: true }), code('DECISION_NOTE_REQUIRED'));
  assert.throws(() => p.validateNote(undefined, { required: true }), code('DECISION_NOTE_REQUIRED'));
  assert.equal(p.validateNote(undefined, { required: false }), null);
  assert.equal(p.validateNote(' ok ', { required: true }), 'ok');
});

test('grant window: future and ≤ 72h', () => {
  const now = new Date('2026-12-01T00:00:00Z');
  const at = (h) => new Date(now.getTime() + h * 3600e3).toISOString();
  assert.ok(p.validateGrantUntil(at(1), now));
  assert.ok(p.validateGrantUntil(at(72), now)); // boundary allowed
  assert.throws(() => p.validateGrantUntil(at(72.01), now), code('GRANT_WINDOW_TOO_LONG'));
  assert.throws(() => p.validateGrantUntil(at(-1), now), code('INVALID_GRANT_WINDOW'));
  assert.throws(() => p.validateGrantUntil('garbage', now), code('INVALID_GRANT_WINDOW'));
  assert.throws(() => p.validateGrantUntil(undefined, now), code('INVALID_GRANT_WINDOW'));
});

test('assertCanEdit guard (report §7.3)', () => {
  const nowMs = Date.now();
  const done = { onboardingCompletedAt: new Date() };
  const grant = (fields, offset) => ({ activeGrant: { requestId: 'r', fields, until: new Date(nowMs + offset) } });
  const run = (o) => p.assertCanEdit({ nowMs, ...o });

  run({ user: {}, lock: undefined, fields: ['firstName'] }); // still onboarding → allowed
  assert.throws(() => run({ user: {}, fields: ['phone'] }), code('FIELD_NOT_GRANTED')); // never editable
  assert.throws(() => run({ user: done, lock: undefined, fields: ['firstName'] }), code('PROFILE_LOCKED'));
  assert.throws(() => run({ user: done, lock: grant(['firstName'], -1000), fields: ['firstName'] }), code('PROFILE_LOCKED')); // expired
  run({ user: done, lock: grant(['firstName', 'dob'], 60e3), fields: ['dob'] });
  assert.throws(() => run({ user: done, lock: grant(['firstName'], 60e3), fields: ['firstName', 'dob'] }), code('FIELD_NOT_GRANTED'));
});

test('patch schema: partial, strict, same field rules as onboarding', () => {
  assert.ok(patchSchema.parse({ firstName: 'Asha' }));
  assert.throws(() => patchSchema.parse({ phone: '+911234567890' }));
  assert.throws(() => patchSchema.parse({ dob: '2999-01-01' }));
  assert.throws(() => patchSchema.parse({ address: { line1: 'x' } }));
});
