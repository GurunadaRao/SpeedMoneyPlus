// Shared setup for loan integration tests (run via `npm run test:emu`): an HTTP server on the real app, plus
// helpers that mint customers, admins and agents with real Firebase Auth emulator tokens.
process.env.NODE_ENV = 'test'; // before config loads: disables rate limiters
const assert = require('node:assert');

const EMU = !!(process.env.FIRESTORE_EMULATOR_HOST && process.env.FIREBASE_AUTH_EMULATOR_HOST);
const PW = 'Loan-Test-Pass-1';
const RUN = Math.random().toString(36).slice(2, 8); // test files run in parallel against one emulator: keep identities unique

function hash(s) { let h = 0; for (const c of s) h = (h * 31 + c.charCodeAt(0)) | 0; return h; }

async function setup(t) {
  const config = require('../../src/config');
  // Tests don't load .env: give them a throwaway PII master key (never a real one).
  if (!config.pii.activeVersion) Object.assign(config.pii, { keys: { 1: require('node:crypto').randomBytes(32) }, activeVersion: 1 });
  const app = require('../../src/app');
  const { auth, db } = require('../../src/config/firebase');
  const adminRepo = require('../../src/admin/admin.repository');
  const hasher = require('../../src/lib/passwordHasher');

  const server = app.listen(0);
  t.after(() => server.close());
  const base = `http://127.0.0.1:${server.address().port}`;

  const api = async (method, path, { token, body, headers, raw } = {}) => {
    const r = await fetch(base + path, {
      method,
      headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}), ...headers },
      body: raw ?? (body ? JSON.stringify(body) : undefined),
    });
    const text = await r.text();
    let json = {};
    try { json = text ? JSON.parse(text) : {}; } catch { /* non-JSON body */ }
    return { status: r.status, body: json, text };
  };
  const expect = (r, status, code) => {
    assert.equal(r.status, status, r.text);
    if (code) assert.equal(r.body.error?.code, code, r.text);
    return r.body;
  };
  const signIn = async (customToken) => {
    const r = await fetch(
      `http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}/identitytoolkit.googleapis.com/v1/accounts:signInWithCustomToken?key=fake`,
      { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ token: customToken, returnSecureToken: true }) },
    );
    return (await r.json()).idToken;
  };

  const admins = new Map();
  // role: super_admin | admin | underwriter | support. Cached per email.
  const admin = async (role, email = `${role}-${RUN}@loan-test.in`) => {
    if (!admins.has(email)) {
      const adminId = await adminRepo.create({ email, name: `Test ${role}`, role, passwordRecord: await hasher.hash(PW) });
      const login = await api('POST', '/api/admin/auth/login', { body: { email, password: PW } });
      assert.equal(login.status, 200, login.text);
      admins.set(email, { adminId, token: await signIn(login.body.customToken) });
    }
    return admins.get(email);
  };

  // An onboarded customer (users/{uid} as Phase 1 leaves it) with a real token.
  const customer = async (uid, extra = {}) => {
    const now = new Date();
    await db().doc(`users/${uid}`).set({
      uid, role: 'customer', accountStatus: 'pending_kyc', phone: extra.phone || `+91${String(9000000000 + (Math.abs(hash(uid)) % 99999999))}`,
      firstName: 'Priya', lastName: 'Sharma', dob: '1992-04-12', onboardingCompletedAt: now, createdAt: now, updatedAt: now, ...extra,
    });
    return { uid, token: await signIn(await auth().createCustomToken(uid, { role: 'customer' })) };
  };

  const agent = async (uid, status = 'active') => {
    const now = new Date();
    await db().doc(`agents/${uid}`).set({ agentId: uid, name: 'Suresh', status, createdAt: now, updatedAt: now });
    return { uid, token: await signIn(await auth().createCustomToken(uid, { role: 'agent' })) };
  };

  return { config, app, api, expect, signIn, admin, customer, agent, db, auth, base };
}

const uniq = (p) => `${p}${Date.now().toString(36)}${Math.random().toString(36).slice(2, 7)}`;
const idem = () => ({ 'Idempotency-Key': uniq('k_').padEnd(12, 'x') });

// A valid live product: ₹10,000–₹2,00,000, tiers 6m@30% and 12m@36%, default charges (₹500 + ₹50).
const productBody = (over = {}) => ({
  title: 'Salary Advance', description: 'Quick salary advance', status: 'live',
  minAmountPaise: 1_000_000, maxAmountPaise: 20_000_000, amountStepPaise: 500_000,
  tiers: [{ tenureMonths: 12, flatRateBps: 3600 }, { tenureMonths: 6, flatRateBps: 3000 }],
  frequencies: ['monthly', 'biweekly'], chargeCodes: ['platform_charge', 'service_charge'], assetDocThresholdPaise: null, ...over,
});

module.exports = { EMU, PW, setup, uniq, idem, productBody };
