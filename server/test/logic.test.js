const test = require('node:test');
const assert = require('node:assert');
const sm = require('../src/onboarding/onboarding.stateMachine');
const steps = require('../src/onboarding/steps');
const { phone, email, toMsg91Identifier } = require('../src/lib/validators');
const { assertUsable } = require('../src/auth/proof.service');
const { deviceSchema } = require('../src/devices/device.service');

test('state machine: only the next step is allowed', () => {
  // Registration (phone + email proofs) creates the account directly at emailVerified, so onboarding starts at `profile`.
  const order = ['emailVerified', 'profileCompleted', 'addressCompleted', 'biometricDecided', 'completed'];
  const stepNames = ['profile', 'address', 'biometric', 'finalize'];
  stepNames.forEach((s, i) => {
    assert.equal(sm.next(order[i], s), order[i + 1]);
    for (const other of order.filter((o) => o !== order[i])) assert.equal(sm.next(other, s), null, `${s} from ${other}`);
  });
  assert.equal(sm.next('abandoned', 'profile'), null);
  assert.equal(sm.next('mobileVerified', 'profile'), null); // legacy state: no longer advances
  assert.equal(sm.next('emailVerified', 'bogus'), null);
  assert.deepEqual(Object.keys(steps).sort(), Object.keys(sm.TRANSITIONS).sort()); // registry ⇄ FSM in sync
});

test('phone/email normalisation', () => {
  for (const ok of ['9876543210', '+919876543210', '91 98765-43210']) assert.equal(phone.parse(ok), '+919876543210');
  for (const bad of ['1234567890', '98765', '+449876543210', '']) assert.throws(() => phone.parse(bad));
  assert.equal(toMsg91Identifier('+919876543210'), '919876543210');
  assert.equal(email.parse('  A@B.com '), 'a@b.com');
});

test('profile / address schemas', () => {
  const p = steps.profile.schema;
  const good = { firstName: 'Asha', lastName: "O'Neil", dob: '1995-04-12', gender: 'female' };
  assert.ok(p.parse(good));
  assert.throws(() => p.parse({ ...good, dob: '2999-01-01' }));
  assert.throws(() => p.parse({ ...good, dob: '1995-02-30' }));
  // Age 21–80 on India's date (the loan rule): 21 today passes, one day short of 21 fails, 18 fails, over 80 fails.
  const ist = new Date(Date.now() + 330 * 60_000);
  const ymd = (years, days = 0) => {
    const d = new Date(Date.UTC(ist.getUTCFullYear() - years, ist.getUTCMonth(), ist.getUTCDate() + days));
    return d.toISOString().slice(0, 10);
  };
  assert.ok(p.parse({ ...good, dob: ymd(21) }));
  assert.throws(() => p.parse({ ...good, dob: ymd(21, 1) }));
  assert.throws(() => p.parse({ ...good, dob: ymd(18) }));
  assert.throws(() => p.parse({ ...good, dob: ymd(81, -1) }));
  assert.throws(() => p.parse({ ...good, firstName: '<b>x</b>' }));
  assert.throws(() => p.parse({ ...good, gender: 'x' }));
  const a = steps.address.schema;
  assert.equal(a.parse({ line1: '12 MG Road', city: 'Pune', state: 'MH', pincode: '411001' }).country, 'IN');
  assert.throws(() => a.parse({ line1: '12 MG Road', city: 'Pune', state: 'MH', pincode: '011001' }));
});

test('proof assertUsable', () => {
  const snap = (d) => ({ exists: !!d, data: () => d });
  const base = { type: 'phone', uid: null, verified: true, consumed: false, expiresAt: new Date(Date.now() + 60e3) };
  assert.ok(assertUsable(snap(base), { type: 'phone' }));
  const rejects = [
    [null, { type: 'phone' }],
    [{ ...base, consumed: true }, { type: 'phone' }],
    [{ ...base, verified: false }, { type: 'phone' }],
    [{ ...base, expiresAt: new Date(Date.now() - 1) }, { type: 'phone' }],
    [base, { type: 'email' }],
    [{ ...base, type: 'email', uid: 'u1' }, { type: 'email', uid: 'u2' }],
  ];
  for (const [d, o] of rejects) assert.throws(() => assertUsable(snap(d), o), { code: 'INVALID_PROOF' });
  assert.ok(assertUsable(snap({ ...base, verified: false }), { type: 'phone', requireVerified: false }));
});

test('device schema: server fallback id allowed, bad id rejected', () => {
  const d = { platform: 'android', model: 'Pixel 8', osVersion: '14', appVersion: '1.0.0' };
  assert.equal(deviceSchema.parse(d).deviceId, undefined);
  assert.throws(() => deviceSchema.parse({ ...d, deviceId: '../x' }));
  assert.throws(() => deviceSchema.parse({ ...d, platform: 'web' }));
});

test('msg91 client: request shape + response mapping', async (t) => {
  const { msg91Provider } = require('../src/lib/msg91');
  Object.assign(require('../src/config').msg91, { widgetId: 'w1', tokenAuth: 't1' });
  const calls = [];
  const real = global.fetch;
  t.after(() => { global.fetch = real; });
  const reply = (json, ok = true) => async (url, init) => {
    calls.push({ url, body: JSON.parse(init.body) });
    return { ok, json: async () => json };
  };

  global.fetch = reply({ type: 'success', message: 'req123' });
  assert.deepEqual(await msg91Provider.send('919876543210'), { reqId: 'req123' });
  // sendOtpMobile, NOT sendOtp: the live API rejects sendOtp for mobile-integration widgets
  assert.equal(calls[0].url, 'https://control.msg91.com/api/v5/widget/sendOtpMobile');
  assert.equal(calls[0].body.identifier, '919876543210');
  assert.deepEqual([calls[0].body.widgetId, calls[0].body.tokenAuth], ['w1', 't1']);

  global.fetch = reply({ type: 'success', message: 'jwt' });
  assert.equal(await msg91Provider.verify('req123', '1234'), true);
  assert.equal(calls[1].url, 'https://control.msg91.com/api/v5/widget/verifyOtp');
  assert.deepEqual([calls[1].body.reqId, calls[1].body.otp], ['req123', '1234']);

  global.fetch = reply({ type: 'success', message: 'retried' });
  await msg91Provider.retry('req123', 'voice');
  assert.equal(calls[2].url, 'https://control.msg91.com/api/v5/widget/retryOtp');
  assert.deepEqual([calls[2].body.reqId, calls[2].body.retryChannel], ['req123', 4]);
  await msg91Provider.retry('req123');
  assert.equal('retryChannel' in calls[3].body, false); // optional
  global.fetch = reply({ type: 'error', code: 708, message: 'error in fetching records' });
  await assert.rejects(msg91Provider.retry('nope'), { code: 'OTP_RESEND_FAILED' });

  global.fetch = reply({ type: 'error', message: 'OTP not match' });
  assert.equal(await msg91Provider.verify('req123', '0000'), false);

  global.fetch = reply({ type: 'error', message: 'bad' });
  await assert.rejects(msg91Provider.send('919876543210'), { code: 'OTP_SEND_FAILED' });

  global.fetch = async () => { throw new Error('network'); };
  await assert.rejects(msg91Provider.send('919876543210'), { code: 'OTP_PROVIDER_UNAVAILABLE' });
});
