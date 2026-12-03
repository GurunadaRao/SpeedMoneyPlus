// End-to-end over HTTP against the Firebase Auth + Firestore emulators: npm run test:emu
// MSG91 is stubbed at the fetch layer (no SMS, no dev bypass); everything else is the real code path.
process.env.NODE_ENV = 'test'; // before config loads: disables rate limiters
const test = require('node:test');
const assert = require('node:assert');

const EMU = process.env.FIRESTORE_EMULATOR_HOST && process.env.FIREBASE_AUTH_EMULATOR_HOST;

test('auth → onboarding → profile lock → edit grant → jobs', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const config = require('../../src/config');
  const app = require('../../src/app');
  const { auth, db } = require('../../src/config/firebase');
  const jobs = require('../../src/jobs');

  Object.assign(config.msg91, { widgetId: 'w', tokenAuth: 't' });
  Object.assign(config.policy, { otpResendCooldownSec: 0, otpMaxPerHour: 1000 });

  const realFetch = global.fetch;
  let reqN = 0;
  const reply = (o) => ({ ok: true, json: async () => o });
  global.fetch = async (url, init) => {
    if (!String(url).startsWith('https://control.msg91.com/')) return realFetch(url, init);
    const b = JSON.parse(init.body);
    if (String(url).endsWith('/sendOtpMobile')) return reply({ type: 'success', message: `req${++reqN}` });
    if (String(url).endsWith('/retryOtp')) return reply({ type: 'success', message: 'retried' });
    return reply(b.otp === '1234' ? { type: 'success', message: 'jwt' } : { type: 'error', message: 'bad otp' });
  };
  const server = app.listen(0);
  t.after(() => { global.fetch = realFetch; server.close(); });
  const base = `http://127.0.0.1:${server.address().port}`;

  const api = async (method, path, { token, body, headers } = {}) => {
    const r = await fetch(base + path, {
      method,
      headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}), ...headers },
      body: body ? JSON.stringify(body) : undefined,
    });
    return { status: r.status, body: await r.json().catch(() => ({})) };
  };
  const expect = (r, status, code) => {
    assert.equal(r.status, status, JSON.stringify(r.body));
    if (code) assert.equal(r.body.error?.code, code, JSON.stringify(r.body));
    return r.body;
  };
  const signIn = async (customToken) => {
    const r = await realFetch(
      `http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}/identitytoolkit.googleapis.com/v1/accounts:signInWithCustomToken?key=fake`,
      { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ token: customToken, returnSecureToken: true }) },
    );
    return (await r.json()).idToken;
  };
  const PW = 'Flow-Cust-Pass1!';
  const phoneProof = async (phone, purpose = 'register') => {
    const { proofId } = expect(await api('POST', '/api/auth/phone/start', { body: { phone, purpose } }), 200);
    const v = expect(await api('POST', '/api/auth/phone/verify', { body: { proofId, otp: '1234' } }), 200);
    assert.equal(v.phoneProof, proofId);
    assert.equal(v.purpose, purpose);
    return proofId;
  };
  // Full sign-up through the real endpoints: phone OTP -> email OTP -> register.
  const registerCustomer = async (phone, mail, password = PW) => {
    const pp = await phoneProof(phone);
    const { proofId } = expect(await api('POST', '/api/auth/email/start', { body: { phoneProof: pp, email: mail } }), 200);
    const { emailProof } = expect(await api('POST', '/api/auth/email/verify', { body: { proofId, otp: '1234' } }), 200);
    return { ...expect(await api('POST', '/api/auth/register', { body: { phoneProof: pp, emailProof, password } }), 201), phoneProof: pp, emailProof };
  };
  const hours = (h) => new Date(Date.now() + h * 3600e3).toISOString();

  // ── OTP + register ────────────────────────────────────────────────────────
  const start = expect(await api('POST', '/api/auth/phone/start', { body: { phone: '98765 00001', purpose: 'register' } }), 200);
  // resend = MSG91 retryOtp on the same challenge; shares the cooldown with start
  config.policy.otpResendCooldownSec = 30;
  const cool = expect(await api('POST', '/api/auth/phone/resend', { body: { proofId: start.proofId } }), 429, 'OTP_COOLDOWN');
  assert.ok(cool.error.retryAfterSec > 0 && cool.error.retryAfterSec <= 30);
  config.policy.otpResendCooldownSec = 0;
  expect(await api('POST', '/api/auth/phone/resend', { body: { proofId: start.proofId, channel: 'voice' } }), 200);
  expect(await api('POST', '/api/auth/phone/resend', { body: { proofId: 'prf_' + '0'.repeat(32) } }), 400, 'INVALID_PROOF');
  expect(await api('POST', '/api/auth/phone/resend', { body: { proofId: start.proofId, channel: 'telegram' } }), 400, 'VALIDATION_ERROR');
  expect(await api('POST', '/api/auth/phone/verify', { body: { proofId: start.proofId, otp: '0000' } }), 400, 'OTP_INVALID');
  const ver = expect(await api('POST', '/api/auth/phone/verify', { body: { proofId: start.proofId, otp: '1234' } }), 200);
  assert.equal(ver.phoneProof, start.proofId);
  expect(await api('POST', '/api/auth/phone/resend', { body: { proofId: start.proofId } }), 409, 'ALREADY_VERIFIED');
  // TTL fields exist on the transient docs
  assert.ok((await db().collection('otp_throttle').limit(1).get()).docs[0].data().expiresAt);
  assert.ok((await db().doc(`auth_proofs/${start.proofId}`).get()).data().expiresAt);

  // email OTP: needs a verified phone proof, and the email proof is bound to it
  expect(await api('POST', '/api/auth/email/start', { body: { phoneProof: 'prf_' + '0'.repeat(32), email: 'asha@example.com' } }), 400, 'INVALID_PROOF');
  const e = expect(await api('POST', '/api/auth/email/start', { body: { phoneProof: start.proofId, email: 'Asha@Example.com' } }), 200);
  expect(await api('POST', '/api/auth/email/resend', { body: { proofId: e.proofId } }), 200);
  expect(await api('POST', '/api/auth/email/resend', { body: { proofId: start.proofId } }), 400, 'INVALID_PROOF'); // a phone proof
  expect(await api('POST', '/api/auth/email/verify', { body: { proofId: e.proofId, otp: '9999' } }), 400, 'OTP_INVALID');
  expect(await api('POST', '/api/auth/email/verify', { body: { proofId: e.proofId, otp: '1234' } }), 200);

  expect(await api('POST', '/api/auth/register', { body: { phoneProof: start.proofId, emailProof: e.proofId, password: 'weak' } }), 400, 'WEAK_PASSWORD');
  const reg = expect(await api('POST', '/api/auth/register', { body: { phoneProof: start.proofId, emailProof: e.proofId, password: PW } }), 201);
  const uid = reg.uid;
  assert.equal(reg.state, 'emailVerified');
  const token = await signIn(reg.customToken);
  // a lost response is retried with the same proofs: same account, fresh token, not a "verification expired" dead end
  const again0 = expect(await api('POST', '/api/auth/register', { body: { phoneProof: start.proofId, emailProof: e.proofId, password: PW } }), 201);
  assert.equal(again0.uid, uid);
  assert.equal(again0.replayed, true);
  assert.equal((await db().collection('users').where('phone', '==', '+919876500001').get()).size, 1);
  assert.deepEqual((await auth().getUser(uid)).customClaims, { role: 'customer' }); // claim set at creation
  const uDoc = (await db().doc(`users/${uid}`).get()).data();
  assert.equal(uDoc.email, 'asha@example.com');
  assert.equal(uDoc.emailVerified, true);

  // ── onboarding (starts at emailVerified: both proofs were spent by register) ──
  assert.equal(expect(await api('GET', '/api/onboarding/state', { token }), 200).state, 'emailVerified');
  const profileBody = { firstName: 'Asha', lastName: 'Rao', dob: '1995-04-12', gender: 'female' };
  const addressBody = { line1: '12 MG Road', city: 'Pune', state: 'Maharashtra', pincode: '411001' };
  expect(await api('POST', '/api/onboarding/address', { token, body: addressBody }), 409, 'ONBOARDING_OUT_OF_ORDER');
  const idem = { 'Idempotency-Key': 'idem-key-0001' };
  const s1 = expect(await api('POST', '/api/onboarding/profile', { token, body: profileBody, headers: idem }), 200);
  assert.equal(s1.state, 'profileCompleted');
  assert.deepEqual(expect(await api('POST', '/api/onboarding/profile', { token, body: profileBody, headers: idem }), 200), s1); // replay
  expect(await api('POST', '/api/onboarding/profile', { token, body: profileBody }), 409, 'ONBOARDING_OUT_OF_ORDER');

  assert.equal(expect(await api('POST', '/api/onboarding/address', { token, body: addressBody }), 200).state, 'addressCompleted');
  assert.equal(expect(await api('POST', '/api/onboarding/biometric', { token, body: { enabled: false } }), 200).state, 'biometricDecided');
  const device = { platform: 'android', model: 'Pixel 8', osVersion: '14', appVersion: '1.0.0' };
  const fin = expect(await api('POST', '/api/onboarding/finalize', { token, body: { device } }), 200);
  assert.equal(fin.state, 'completed');
  assert.match(fin.deviceId, /^srv_/); // server fallback id (decision #6)

  const user = (await db().doc(`users/${uid}`).get()).data();
  assert.equal(user.accountStatus, 'pending_kyc');
  assert.equal(user.email, 'asha@example.com');
  assert.ok(user.onboardingCompletedAt);
  const ev = await db().collection(`device_events/${uid}/events`).get();
  assert.equal(ev.size, 1);
  assert.deepEqual(Object.keys(ev.docs[0].data()).sort(), ['appVersion', 'at', 'deviceId', 'event', 'expireAt', 'model', 'osVersion', 'platform']); // PII-free (+TTL field)
  expect(await api('POST', '/api/devices/heartbeat', { token, body: { ...device, deviceId: 'dev-1' } }), 200);
  expect(await api('POST', '/api/devices/heartbeat', { token, body: { ...device, deviceId: 'dev-1' } }), 200); // debounced: no new writes
  assert.equal((await db().collection(`device_events/${uid}/events`).get()).size, 2);
  expect(await api('POST', '/api/devices/heartbeat', { token, body: { ...device, deviceId: 'dev-1', fcmToken: 'tok-1' } }), 200); // token change bypasses debounce
  assert.equal((await db().collection(`device_events/${uid}/events`).get()).size, 3);

  // completed session carries a purge TTL and is out of the abandon query; after purge /state falls back to the user doc
  const sess = (await db().doc(`onboarding_sessions/${uid}`).get()).data();
  assert.ok(sess.purgeAt);
  assert.equal(sess.expiresAt, null);
  await db().doc(`onboarding_sessions/${uid}`).delete(); // what the TTL policy does after sessionRetentionDays
  assert.equal(expect(await api('GET', '/api/onboarding/state', { token }), 200).state, 'completed');
  assert.equal((await db().collection('audit_events').where('uid', '==', uid).get()).empty, false);

  // ── locked profile ────────────────────────────────────────────────────────
  const prof = expect(await api('GET', '/api/profile', { token }), 200);
  assert.equal(prof.lock.locked, true);
  assert.equal(prof.profile.firstName, 'Asha');
  expect(await api('PATCH', '/api/profile', { token, body: { firstName: 'Zed' } }), 403, 'PROFILE_LOCKED');
  expect(await api('PATCH', '/api/profile', { token, body: { phone: '+911234567890' } }), 403, 'FIELD_NOT_GRANTED');

  // ── edit request validation ───────────────────────────────────────────────
  const good = { requestedFields: ['firstName'], reasonCategory: 'name_correction', reason: 'Name misspelt at signup' };
  expect(await api('POST', '/api/profile/edit-requests', { token, body: { ...good, reason: 'short' } }), 400, 'REASON_TOO_SHORT');
  expect(await api('POST', '/api/profile/edit-requests', { token, body: { ...good, reason: undefined } }), 400, 'REASON_REQUIRED');
  expect(await api('POST', '/api/profile/edit-requests', { token, body: { ...good, reason: 'see http://x.example now' } }), 400, 'REASON_INVALID');
  expect(await api('POST', '/api/profile/edit-requests', { token, body: { ...good, reasonCategory: undefined } }), 400, 'VALIDATION_ERROR');
  const r1 = expect(await api('POST', '/api/profile/edit-requests', { token, body: good }), 201).requestId;
  expect(await api('POST', '/api/profile/edit-requests', { token, body: good }), 409, 'PENDING_REQUEST_EXISTS');

  // ── admin approve (+ window rules) ────────────────────────────────────────
  // A real admin account + the real login endpoint (a bare `role: admin` claim is no longer enough).
  const hasher = require('../../src/lib/passwordHasher');
  await require('../../src/admin/admin.repository').create({
    email: 'flow-admin@speedmoney.in', name: 'Flow Admin', role: 'underwriter', passwordRecord: await hasher.hash('Flow-Admin-Pass-1'),
  });
  const adminLogin = expect(await api('POST', '/api/admin/auth/login', { body: { email: 'flow-admin@speedmoney.in', password: 'Flow-Admin-Pass-1' } }), 200);
  const admin = await signIn(adminLogin.customToken);
  expect(await api('GET', '/api/admin/profile-edit-requests', { token }), 403, 'FORBIDDEN'); // customer on admin route
  const listed = expect(await api('GET', '/api/admin/profile-edit-requests?status=pending&category=name_correction', { token: admin }), 200);
  assert.ok(listed.requests.some((r) => r.requestId === r1));

  const A = (id, body, tk = admin) => api('POST', `/api/admin/profile-edit-requests/${id}/approve`, { token: tk, body });
  expect(await A(r1, { accessGrantedUntil: hours(73) }), 400, 'GRANT_WINDOW_TOO_LONG');
  expect(await A(r1, { accessGrantedUntil: hours(-1) }), 400, 'INVALID_GRANT_WINDOW');
  expect(await A(r1, { accessGrantedUntil: hours(2) }), 200);
  expect(await A(r1, { accessGrantedUntil: hours(2) }), 409, 'REQUEST_NOT_PENDING');
  expect(await api('POST', `/api/profile/edit-requests/${r1}/cancel`, { token }), 409, 'REQUEST_NOT_PENDING'); // decision #12

  // ── grant is field-scoped and multi-use inside the window (decision #10) ──
  assert.deepEqual(expect(await api('PATCH', '/api/profile', { token, body: { firstName: 'Ashaa' } }), 200).updated, ['firstName']);
  assert.deepEqual(expect(await api('PATCH', '/api/profile', { token, body: { firstName: 'Ashaa' } }), 200).updated, []); // no-op
  assert.deepEqual(expect(await api('PATCH', '/api/profile', { token, body: { firstName: 'Asha' } }), 200).updated, ['firstName']);
  expect(await api('PATCH', '/api/profile', { token, body: { lastName: 'X' } }), 403, 'FIELD_NOT_GRANTED');
  expect(await api('PATCH', '/api/profile', { token, body: { firstName: '' } }), 400, 'VALIDATION_ERROR');
  const notes = (await db().collection(`users/${uid}/notifications`).get()).docs.map((d) => d.data());
  assert.equal(notes.some((n) => n.type === 'profile_edit_approved'), true);
  assert.ok(notes.every((n) => n.expireAt)); // TTL field on every notification
  assert.equal((await db().doc(`profile_edit_requests/${r1}`).get()).data().purgeAt, undefined); // approved: not terminal yet
  assert.equal(expect(await api('GET', '/api/profile', { token }), 200).lock.locked, false);

  // ── second grant supersedes the first (decision #11) ──────────────────────
  const r2 = expect(await api('POST', '/api/profile/edit-requests', { token, body: { requestedFields: ['dob'], reasonCategory: 'dob_correction', reason: 'Wrong DOB entered earlier' } }), 201).requestId;
  expect(await A(r2, { accessGrantedUntil: hours(2) }), 200);
  const old = (await db().doc(`profile_edit_requests/${r1}`).get()).data();
  assert.equal(old.status, 'expired');
  assert.equal(old.supersededBy, r2);
  assert.ok(old.purgeAt); // superseded = terminal → purge TTL set
  expect(await api('PATCH', '/api/profile', { token, body: { firstName: 'Zed' } }), 403, 'FIELD_NOT_GRANTED');
  assert.deepEqual(expect(await api('PATCH', '/api/profile', { token, body: { dob: '1995-04-13' } }), 200).updated, ['dob']);

  // ── grant expiry job re-locks ─────────────────────────────────────────────
  const past = new Date(Date.now() - 1000);
  await db().doc(`profile_edit_requests/${r2}`).update({ accessGrantedUntil: past });
  await db().doc(`profile_edit_locks/${uid}`).update({ 'activeGrant.until': past });
  expect(await api('PATCH', '/api/profile', { token, body: { dob: '1995-04-14' } }), 403, 'PROFILE_LOCKED'); // guard checks time itself
  assert.equal(await jobs.expireGrants(), 1);
  assert.equal((await db().doc(`profile_edit_requests/${r2}`).get()).data().status, 'expired');
  assert.ok((await db().doc(`profile_edit_requests/${r2}`).get()).data().purgeAt);
  assert.equal((await db().doc(`profile_edit_locks/${uid}`).get()).data().activeGrant, undefined);
  assert.equal(await jobs.expireGrants(), 0); // idempotent

  // ── reject → note required → 3-day cooldown (decision #13) ────────────────
  const r3 = expect(await api('POST', '/api/profile/edit-requests', { token, body: { requestedFields: ['gender'], reasonCategory: 'documentation', reason: 'Documents list another gender' } }), 201).requestId;
  const R = (id, body) => api('POST', `/api/admin/profile-edit-requests/${id}/reject`, { token: admin, body });
  expect(await R(r3, {}), 400, 'DECISION_NOTE_REQUIRED');
  expect(await R(r3, { decisionNote: 'Please attach proof' }), 200);
  assert.ok((await db().doc(`profile_edit_requests/${r3}`).get()).data().purgeAt);
  const cd = expect(await api('POST', '/api/profile/edit-requests', { token, body: good }), 429, 'REQUEST_COOLDOWN');
  assert.ok(Date.parse(cd.error.cooldownUntil) > Date.now() + 2.9 * 864e5);

  // ── stale pending expiry + customer cancel ────────────────────────────────
  await db().doc(`profile_edit_locks/${uid}`).update({ cooldownUntil: past });
  const r4 = expect(await api('POST', '/api/profile/edit-requests', { token, body: good }), 201).requestId;
  await db().doc(`profile_edit_requests/${r4}`).update({ expiresAt: past });
  assert.equal(await jobs.expireStalePending(), 1);
  assert.equal((await db().doc(`profile_edit_requests/${r4}`).get()).data().status, 'expired');
  const r5 = expect(await api('POST', '/api/profile/edit-requests', { token, body: good }), 201).requestId;
  assert.equal(expect(await api('POST', `/api/profile/edit-requests/${r5}/cancel`, { token }), 200).status, 'cancelled');
  assert.ok((await db().doc(`profile_edit_requests/${r5}`).get()).data().purgeAt);
  assert.equal(expect(await api('GET', '/api/profile/edit-requests', { token }), 200).requests.length, 5);

  // ── a registered number cannot sign up again (no SMS is even sent) ─────────
  expect(await api('POST', '/api/auth/phone/start', { body: { phone: '9876500001', purpose: 'register' } }), 409, 'PHONE_IN_USE');

  // ── abandoned onboarding: identity released, can start over ───────────────
  const ab2 = await registerCustomer('9876500002', 'two@example.com');
  await db().doc(`onboarding_sessions/${ab2.uid}`).update({ expiresAt: past });
  assert.equal(await jobs.abandonSessions(), 1);
  assert.equal((await db().doc(`onboarding_sessions/${ab2.uid}`).get()).data().state, 'abandoned');
  assert.ok((await db().doc(`onboarding_sessions/${ab2.uid}`).get()).data().purgeAt);
  assert.equal((await db().doc('phone_index/+919876500002').get()).exists, false);
  assert.equal((await db().doc('email_index/two@example.com').get()).exists, false);
  assert.equal((await db().doc(`users/${ab2.uid}`).get()).data().accountStatus, 'abandoned');
  await assert.rejects(auth().getUser(ab2.uid), { code: 'auth/user-not-found' });
  const ab3 = await registerCustomer('9876500002', 'two@example.com');
  assert.notEqual(ab3.uid, ab2.uid);
  assert.equal(await jobs.abandonSessions(), 0); // completed sessions (expiresAt:null) are never touched

  // Cloud Scheduler endpoint runs the real job
  config.jobsSecret = 's'.repeat(32);
  t.after(() => { config.jobsSecret = undefined; });
  const viaHttp = await api('POST', '/internal/jobs/expireGrants', { headers: { 'X-Job-Secret': config.jobsSecret } });
  assert.deepEqual(expect(viaHttp, 200), { job: 'expireGrants', processed: 0 });
});
