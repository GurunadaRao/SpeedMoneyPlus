// Customer sign-up, email + password sign-in and forgot-password, end to end against the emulators (npm run test:emu).
// MSG91 is stubbed at the fetch layer (OTP is always 1234); everything else is the real code path.
const test = require('node:test');
const assert = require('node:assert');
const { EMU, uniq } = require('../helpers/emu');

const PW = 'Auth-Flow-Pass1!';
const NEW_PW = 'Brand-New-Pass2#';

test('register, password sign-in, reset', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = require('../helpers/emu');
  const { config, api, expect, auth, db, signIn } = await h.setup(t);
  Object.assign(config.msg91, { widgetId: 'w', tokenAuth: 't' });
  Object.assign(config.policy, { otpResendCooldownSec: 0, otpMaxPerHour: 1000 });

  const realFetch = global.fetch;
  let n = 0;
  const reply = (o) => ({ ok: true, json: async () => o });
  global.fetch = async (url, init) => {
    if (!String(url).startsWith('https://control.msg91.com/')) return realFetch(url, init);
    if (String(url).endsWith('/sendOtpMobile')) return reply({ type: 'success', message: `req${++n}` });
    return reply(JSON.parse(init.body).otp === '1234' ? { type: 'success', message: 'jwt' } : { type: 'error', message: 'bad otp' });
  };
  t.after(() => { global.fetch = realFetch; });

  const phoneNo = () => `9${String(Math.floor(Math.random() * 1e9)).padStart(9, '0')}`;
  const phoneProof = async (phone, purpose = 'register') => {
    const { proofId } = expect(await api('POST', '/api/auth/phone/start', { body: { phone, purpose } }), 200);
    expect(await api('POST', '/api/auth/phone/verify', { body: { proofId, otp: '1234' } }), 200);
    return proofId;
  };
  const emailProof = async (pp, email) => {
    const { proofId } = expect(await api('POST', '/api/auth/email/start', { body: { phoneProof: pp, email } }), 200);
    expect(await api('POST', '/api/auth/email/verify', { body: { proofId, otp: '1234' } }), 200);
    return proofId;
  };
  const register = async (phone, email, password = PW) => {
    const pp = await phoneProof(phone);
    const ep = await emailProof(pp, email);
    return { pp, ep, res: await api('POST', '/api/auth/register', { body: { phoneProof: pp, emailProof: ep, password } }) };
  };
  // What the app does for login: Firebase email + password directly (no server hop).
  const passwordSignIn = async (email, password) => {
    const r = await realFetch(`http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=fake`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ email, password, returnSecureToken: true }),
    });
    return { status: r.status, body: await r.json() };
  };
  const claims = (idToken) => JSON.parse(Buffer.from(idToken.split('.')[1], 'base64url').toString());
  const userExists = (email) => auth().getUserByEmail(email).then(() => true, (e) => (e.code === 'auth/user-not-found' ? false : Promise.reject(e)));

  // ── purpose and ownership are enforced before any SMS ─────────────────────
  const phone = phoneNo();
  const email = `${uniq('a')}@example.com`;
  const { res } = await register(phone, email);
  const reg = expect(res, 201);
  const sent = n;
  expect(await api('POST', '/api/auth/phone/start', { body: { phone, purpose: 'register' } }), 409, 'PHONE_IN_USE');
  expect(await api('POST', '/api/auth/phone/start', { body: { phone: phoneNo(), purpose: 'reset' } }), 404, 'USER_NOT_FOUND');
  expect(await api('POST', '/api/auth/phone/start', { body: { phone: phoneNo() } }), 400, 'VALIDATION_ERROR'); // purpose required
  assert.equal(n, sent, 'no OTP was sent for any refused request');

  // ── email + password sign-in: token carries the role claim, and the API accepts it ──
  const si = await passwordSignIn(email, PW);
  assert.equal(si.status, 200, JSON.stringify(si.body));
  assert.equal(claims(si.body.idToken).role, 'customer');
  assert.equal(expect(await api('GET', '/api/onboarding/state', { token: si.body.idToken }), 200).state, 'emailVerified');
  assert.equal((await passwordSignIn(email, 'Wrong-Pass1!')).status, 400); // Firebase answers INVALID_LOGIN_CREDENTIALS
  const rec = await auth().getUser(reg.uid);
  assert.equal(rec.email, email);
  assert.equal(rec.emailVerified, true);
  assert.equal(rec.phoneNumber, `+91${phone}`);
  assert.deepEqual(rec.customClaims, { role: 'customer' });
  assert.equal((await db().doc(`email_index/${email}`).get()).data().uid, reg.uid);

  // ── proofs cannot be spent on another job ─────────────────────────────────
  const resetProof = await phoneProof(phone, 'reset');
  const stranger = await phoneProof(phoneNo());
  expect(await api('POST', '/api/auth/email/start', { body: { phoneProof: resetProof, email: `${uniq('b')}@example.com` } }), 400, 'INVALID_PROOF'); // reset proof can't start a sign-up
  const mail2 = `${uniq('c')}@example.com`;
  const ep2 = await emailProof(stranger, mail2);
  const pp3 = await phoneProof(phoneNo());
  expect(await api('POST', '/api/auth/register', { body: { phoneProof: pp3, emailProof: ep2, password: PW } }), 400, 'INVALID_PROOF'); // email proof belongs to `stranger`
  expect(await api('POST', '/api/auth/register', { body: { phoneProof: resetProof, emailProof: ep2, password: PW } }), 400, 'INVALID_PROOF'); // reset proof can't register
  assert.equal(await userExists(mail2), false, 'a refused register leaves no auth user behind');

  // ── duplicate / staff emails are refused at the email step, before the OTP ─
  expect(await api('POST', '/api/auth/email/start', { body: { phoneProof: stranger, email } }), 409, 'EMAIL_IN_USE');
  const staffMail = `${uniq('staff')}@speedmoney.in`;
  await auth().createUser({ email: staffMail, password: 'Staff-Pass-1!' });
  expect(await api('POST', '/api/auth/email/start', { body: { phoneProof: stranger, email: staffMail } }), 409, 'EMAIL_IN_USE');

  // ── weak passwords name what is missing ───────────────────────────────────
  const weak = expect(await api('POST', '/api/auth/register', { body: { phoneProof: stranger, emailProof: ep2, password: 'alllowercase' } }), 400, 'WEAK_PASSWORD');
  assert.deepEqual(weak.error.missing, ['an uppercase letter', 'a digit', 'a special character']);

  // ── a failure part-way rolls everything back and keeps the proofs usable ──
  const raced = phoneNo();
  const ppR = await phoneProof(raced);
  const epR = await emailProof(ppR, `${uniq('r')}@example.com`);
  await db().doc(`phone_index/+91${raced}`).set({ uid: 'someone-else', createdAt: new Date() }); // another sign-up wins the race
  expect(await api('POST', '/api/auth/register', { body: { phoneProof: ppR, emailProof: epR, password: PW } }), 409, 'PHONE_IN_USE');
  assert.equal((await db().doc(`auth_proofs/${ppR}`).get()).data().consumed, false, 'proofs are not spent by a failed register');
  await assert.rejects(auth().getUserByPhoneNumber(`+91${raced}`), { code: 'auth/user-not-found' });
  await db().doc(`phone_index/+91${raced}`).delete();
  assert.equal((await api('POST', '/api/auth/register', { body: { phoneProof: ppR, emailProof: epR, password: PW } })).status, 201); // the retry works

  // ── forgot password ───────────────────────────────────────────────────────
  await new Promise((r) => setTimeout(r, 1100)); // token revocation has 1s resolution
  expect(await api('POST', '/api/auth/password/reset', { body: { phoneProof: resetProof, newPassword: 'short' } }), 400, 'WEAK_PASSWORD');
  const out = expect(await api('POST', '/api/auth/password/reset', { body: { phoneProof: resetProof, newPassword: NEW_PW } }), 200);
  assert.equal(out.email, email);
  assert.equal((await passwordSignIn(email, NEW_PW)).status, 200);
  assert.equal((await passwordSignIn(email, PW)).status, 400, 'old password no longer works');
  expect(await api('GET', '/api/onboarding/state', { token: si.body.idToken }), 401, 'UNAUTHENTICATED'); // old session revoked
  expect(await api('POST', '/api/auth/password/reset', { body: { phoneProof: resetProof, newPassword: NEW_PW } }), 400, 'INVALID_PROOF'); // single use
  const regProof = await phoneProof(phoneNo());
  expect(await api('POST', '/api/auth/password/reset', { body: { phoneProof: regProof, newPassword: NEW_PW } }), 400, 'INVALID_PROOF'); // a register proof can't reset
  assert.equal((await db().collection('audit_events').where('uid', '==', reg.uid).where('type', '==', 'password_reset').get()).size, 1);

  // ── forgot password → "Skip & sign in": a verified reset code signs the owner in, password unchanged ──
  const skipProof = await phoneProof(phone, 'reset');
  const skip = expect(await api('POST', '/api/auth/login/otp', { body: { phoneProof: skipProof } }), 200);
  const skipToken = await signIn(skip.customToken);
  assert.equal(expect(await api('GET', '/api/onboarding/state', { token: skipToken }), 200).state, 'emailVerified');
  assert.equal((await passwordSignIn(email, NEW_PW)).status, 200, 'password untouched');
  expect(await api('POST', '/api/auth/login/otp', { body: { phoneProof: skipProof } }), 400, 'INVALID_PROOF'); // single use
  expect(await api('POST', '/api/auth/password/reset', { body: { phoneProof: skipProof, newPassword: NEW_PW } }), 400, 'INVALID_PROOF'); // spent: can't also reset
  const regProof2 = await phoneProof(phoneNo());
  expect(await api('POST', '/api/auth/login/otp', { body: { phoneProof: regProof2 } }), 400, 'INVALID_PROOF'); // a sign-up code can't sign in
});
