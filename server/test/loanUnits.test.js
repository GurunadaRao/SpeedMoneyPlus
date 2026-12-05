// Unit tests (no emulator) for the loan helpers: identifier validators, masks, state table, gateway signatures, production guards.
process.env.NODE_ENV = 'test';
const test = require('node:test');
const assert = require('node:assert');
const crypto = require('node:crypto');
const path = require('node:path');
const { execFileSync } = require('node:child_process');

const verhoeff = require('../src/lib/verhoeff');
const { aadhaar, pan, ifsc, bankAccount } = require('../src/lib/validators');
const { maskAadhaar, maskPan, maskAccount } = require('../src/security/mask');
const { dto } = require('../src/security/dto');
const { fsm, OPEN_STATES, TERMINAL_STATES } = require('../src/loans/loan.fsm');
const { FakeGateway, sign } = require('../src/loans/gateway');

test('verhoeff: the published example, round trips, and every single-digit error is caught', () => {
  assert.equal(verhoeff.checkDigit('236'), 3); // the standard worked example: 2363 is valid
  assert.ok(verhoeff.isValid('2363') && !verhoeff.isValid('2364'));
  for (const base of ['99994105705', '23412341234', '56789012345']) {
    const full = base + verhoeff.checkDigit(base);
    assert.ok(verhoeff.isValid(full), full);
    for (let i = 0; i < full.length; i++) {
      for (const d of '0123456789') if (d !== full[i]) assert.ok(!verhoeff.isValid(full.slice(0, i) + d + full.slice(i + 1)), `${full} with digit ${i} → ${d}`);
    }
  }
  for (const bad of ['', 'abc', '12 34']) assert.equal(verhoeff.isValid(bad), false);
});

test('aadhaar: normalises spaces, needs 12 digits not starting 0/1, and a valid checksum', () => {
  const base = '99994105705'; const good = base + verhoeff.checkDigit(base);
  assert.equal(aadhaar.parse(good), good);
  assert.equal(aadhaar.parse(`${good.slice(0, 4)} ${good.slice(4, 8)} ${good.slice(8)}`), good);
  assert.equal(aadhaar.parse(`${good.slice(0, 4)}-${good.slice(4, 8)}-${good.slice(8)}`), good);
  for (const bad of ['123456789012', '023456789012', '99994105705', `${good}0`, '99994105705x', `${base}${(verhoeff.checkDigit(base) + 1) % 10}`, 5, null]) {
    assert.equal(aadhaar.safeParse(bad).success, false, String(bad));
  }
});

test('pan, ifsc, bank account: exact shapes, case-normalised', () => {
  assert.equal(pan.parse(' abcpe1234f '), 'ABCPE1234F');
  for (const t of 'ABCFGHJKLPT') assert.ok(pan.safeParse(`ABC${t}E1234F`).success, `holder type ${t}`);
  for (const bad of ['ABCDE1234F', 'ABCPE1234', 'ABCPE12345', '1BCPE1234F', 'ABCPE1234FF', 'ABC1E1234F']) assert.equal(pan.safeParse(bad).success, false, bad);
  assert.equal(ifsc.parse(' hdfc0001234'), 'HDFC0001234');
  assert.ok(ifsc.safeParse('SBIN0ABC123').success);
  for (const bad of ['HDFC1001234', 'HDF0001234', 'HDFC000123', 'HDFC00012345', '1234C0001234']) assert.equal(ifsc.safeParse(bad).success, false, bad);
  assert.equal(bankAccount.parse(' 50100123456789 '), '50100123456789');
  for (const bad of ['12345678', '1'.repeat(19), '5010 0123 4567', 'ABCDEFGHIJ', '-50100123456']) assert.equal(bankAccount.safeParse(bad).success, false, bad);
});

test('masks show the last four only and never the original', () => {
  assert.equal(maskAadhaar('999941057058'), 'XXXX XXXX 7058');
  assert.equal(maskPan('ABCPE1234F'), 'XXXXXX234F');
  assert.equal(maskAccount('50100123456789'), 'XXXXXXXXXX6789');
  assert.equal(maskAccount('123456789'), 'XXXXX6789');
  assert.ok(!maskAadhaar('999941057058').includes('9999') && !maskAccount('50100123456789').includes('5010'));
});

test('dto: JavaScript dates become ISO strings (create responses are built before Firestore returns timestamps)', () => {
  const out = dto({ at: true, nested: { when: true } })({ at: new Date('2026-12-01T10:00:00Z'), nested: { when: new Date('2026-12-02T00:00:00Z') }, secret: 'x' });
  assert.deepEqual(out, { at: '2026-12-01T10:00:00.000Z', nested: { when: '2026-12-02T00:00:00.000Z' } });
});

test('loan state table: the only legal moves, terminal states, and the single-loan lock states', () => {
  const legal = { UNDER_REVIEW: { approve: 'APPROVED', reject: 'REJECTED', cancel: 'CANCELLED' }, APPROVED: { disburse: 'ACTIVE', reject: 'REJECTED', cancel: 'CANCELLED' }, ACTIVE: { close: 'CLOSED' }, CLOSED: { reopen: 'ACTIVE' }, REJECTED: {}, CANCELLED: {} };
  const events = ['approve', 'reject', 'cancel', 'disburse', 'close', 'reopen', 'constructor', '__proto__'];
  for (const [state, moves] of Object.entries(legal)) {
    for (const e of events) assert.equal(fsm.next(state, e), Object.hasOwn(moves, e) ? moves[e] : null, `${state} --${e}-->`);
  }
  assert.ok(fsm.isTerminal('REJECTED') && fsm.isTerminal('CANCELLED'));
  assert.deepEqual(OPEN_STATES, ['UNDER_REVIEW', 'APPROVED', 'ACTIVE']);
  assert.deepEqual(TERMINAL_STATES, ['CLOSED', 'REJECTED', 'CANCELLED']);
  assert.throws(() => fsm.assert('REJECTED', 'approve'), { code: 'ILLEGAL_TRANSITION' });
  assert.throws(() => fsm.assert('ACTIVE', 'reject'), { code: 'ILLEGAL_TRANSITION' }); // a disbursed loan cannot be rejected
});

test('gateway webhook: only an exact HMAC over the raw bytes is accepted', () => {
  const gw = new FakeGateway({ webhookSecret: 'unit-test-secret-0123456789', keyId: 'k' });
  const raw = Buffer.from(JSON.stringify({ event: 'payment.captured', a: 1 }));
  const good = sign('unit-test-secret-0123456789', raw);
  assert.deepEqual(gw.parseWebhook(raw, good), { event: 'payment.captured', a: 1 });
  for (const bad of [undefined, null, '', 'abc', good.slice(0, -1), `${good}0`, sign('other-secret', raw)]) {
    assert.throws(() => gw.parseWebhook(raw, bad), { code: 'INVALID_SIGNATURE' }, String(bad));
  }
  assert.throws(() => gw.parseWebhook(Buffer.from(`${raw}x`), good), { code: 'INVALID_SIGNATURE' }); // body altered after signing
  assert.throws(() => gw.parseWebhook(raw.toString(), good), { code: 'INVALID_SIGNATURE' }); // a parsed/stringified body is not the raw bytes
  assert.throws(() => gw.parseWebhook(Buffer.alloc(0), good), { code: 'INVALID_SIGNATURE' });
  const notJson = Buffer.from('not json');
  assert.throws(() => gw.parseWebhook(notJson, sign('unit-test-secret-0123456789', notJson)), { code: 'INVALID_PAYLOAD' });
});

test('checkout signature: HMAC(key_secret, "order|payment"), nothing else', () => {
  const gw = new FakeGateway({ webhookSecret: 'w', keyId: 'k', keySecret: 'key-secret-unit' });
  const good = sign('key-secret-unit', 'order_1|pay_1');
  assert.equal(gw.checkoutSignatureValid('order_1', 'pay_1', good), true);
  for (const [o, p, s] of [['order_2', 'pay_1', good], ['order_1', 'pay_2', good], ['order_1', 'pay_1', sign('w', 'order_1|pay_1')], ['order_1', 'pay_1', undefined], ['order_1', 'pay_1', good.slice(1)]]) {
    assert.equal(gw.checkoutSignatureValid(o, p, s), false, `${o} ${p} ${s}`);
  }
});

test('Razorpay client: a missing payment reads as null; other failures are provider errors', async () => {
  const { RazorpayGateway } = require('../src/loans/gateway');
  const gw = new RazorpayGateway({ webhookSecret: 'w', keyId: 'k', keySecret: 's' });
  const real = global.fetch;
  try {
    global.fetch = async () => ({ ok: false, status: 404, json: async () => ({}) });
    assert.equal(await gw.fetchPayment('pay_x'), null);
    await assert.rejects(gw.createOrder({ orderId: 'ord_1', amountPaise: 100 }), { code: 'PAYMENT_PROVIDER_ERROR' }); // a 404 on create is an error
    global.fetch = async () => ({ ok: false, status: 500, json: async () => ({}) });
    await assert.rejects(gw.fetchPayment('pay_x'), { code: 'PAYMENT_PROVIDER_ERROR' });
    global.fetch = async () => { throw new Error('timeout'); };
    await assert.rejects(gw.fetchOrderPayments('order_x'), { code: 'PAYMENT_PROVIDER_UNAVAILABLE' });
    global.fetch = async () => ({ ok: true, status: 200, json: async () => ({ items: [{ id: 'pay_1' }] }) });
    assert.deepEqual(await gw.fetchQrPayments('qr_1'), [{ id: 'pay_1' }]);
  } finally { global.fetch = real; }
});

test('config: production refuses dev-only settings', () => {
  const run = (env) => {
    try {
      execFileSync(process.execPath, ['-e', "require('./src/config')"], { cwd: path.join(__dirname, '..'), env: { PATH: process.env.PATH, ...env }, stdio: 'pipe' });
      return 'ok';
    } catch (e) { return String(e.stderr); }
  };
  const key = JSON.stringify({ 1: crypto.randomBytes(32).toString('base64') });
  const prod = { NODE_ENV: 'production', PII_KEYS: key, PII_ACTIVE_KEY: '1' };
  const full = { ...prod, FILE_STORE: 'firebase', FIREBASE_STORAGE_BUCKET: 'b.appspot.com', PAYMENT_GATEWAY: 'razorpay', RAZORPAY_KEY_ID: 'rzp_live_x', RAZORPAY_KEY_SECRET: 's'.repeat(20), RAZORPAY_WEBHOOK_SECRET: 'w'.repeat(20), DOC_STORE: 'cloudinary', CLOUDINARY_URL: 'cloudinary://key:secret@demo', DOC_SIGNING_SECRET: 'd'.repeat(40) };
  assert.equal(run(full), 'ok');
  assert.match(run(prod), /FILE_STORE=firebase or cloudinary is required in production/);
  // Outside production Razorpay runs only with TEST keys (live keys move real money)
  const rzp = { PAYMENT_GATEWAY: 'razorpay', RAZORPAY_KEY_SECRET: 's'.repeat(20), RAZORPAY_WEBHOOK_SECRET: 'w'.repeat(20) };
  assert.match(run({ NODE_ENV: 'development', ...rzp, RAZORPAY_KEY_ID: 'rzp_live_abc' }), /needs Razorpay TEST keys/);
  assert.equal(run({ NODE_ENV: 'development', ...rzp, RAZORPAY_KEY_ID: 'rzp_test_abc' }), 'ok');
  assert.equal(run(full), 'ok', 'production keeps its live keys');
  // All secrets as one Secret Manager value (APP_SECRETS): fills in what is not set directly; bad shapes refused
  const { RAZORPAY_KEY_SECRET: s1, RAZORPAY_WEBHOOK_SECRET: s2, DOC_SIGNING_SECRET: s3, CLOUDINARY_URL: s4, ...noSecrets } = full;
  const bundle = JSON.stringify({ RAZORPAY_KEY_SECRET: s1, RAZORPAY_WEBHOOK_SECRET: s2, DOC_SIGNING_SECRET: s3, CLOUDINARY_URL: s4 });
  assert.match(run(noSecrets), /required/, 'without the bundle the secrets are missing');
  assert.equal(run({ ...noSecrets, APP_SECRETS: bundle }), 'ok');
  assert.match(run({ ...noSecrets, APP_SECRETS: '{not json' }), /APP_SECRETS must be a JSON object/);
  assert.match(run({ ...noSecrets, APP_SECRETS: '{"DOC_SIGNING_SECRET":42}' }), /APP_SECRETS\.DOC_SIGNING_SECRET must be a string/);
  // KYC files on Cloudinary: relayed through the server, so it needs its public address and a shared link key.
  const { FIREBASE_STORAGE_BUCKET: _bucket, ...cloud } = { ...full, FILE_STORE: 'cloudinary' };
  assert.match(run(cloud), /PUBLIC_URL is required when FILE_STORE=cloudinary/);
  assert.match(run({ ...cloud, PUBLIC_URL: 'https://api.example.in' }), /FILE_LINK_SECRET is required in production/);
  assert.equal(run({ ...cloud, PUBLIC_URL: 'https://api.example.in', FILE_LINK_SECRET: 'f'.repeat(40) }), 'ok');
  const { CLOUDINARY_URL: _u, ...parts } = { ...cloud, PUBLIC_URL: 'https://api.example.in', FILE_LINK_SECRET: 'f'.repeat(40) };
  assert.match(run(parts), /CLOUDINARY_URL \(or CLOUDINARY_CLOUD_NAME/);
  assert.equal(run({ ...parts, CLOUDINARY_CLOUD_NAME: 'demo', CLOUDINARY_API_KEY: 'k', CLOUDINARY_API_SECRET: 's' }), 'ok');
  assert.match(run({ ...cloud, DEV_PUBLIC_URL: 'http://127.0.0.1:8860' }), /PUBLIC_URL is required/, 'DEV_PUBLIC_URL is ignored in production');
  assert.match(run({ ...prod, FILE_STORE: 'firebase', FIREBASE_STORAGE_BUCKET: 'b' }), /PAYMENT_GATEWAY=razorpay is required in production/);
  const { RAZORPAY_WEBHOOK_SECRET: _omit, ...noSecret } = full;
  assert.match(run(noSecret), /RAZORPAY_KEY_ID, RAZORPAY_KEY_SECRET and RAZORPAY_WEBHOOK_SECRET are required/);
  assert.notEqual(run({ ...full, RAZORPAY_WEBHOOK_SECRET: 'short' }), 'ok', 'a short webhook secret is refused');
  const { FIREBASE_STORAGE_BUCKET: _b, ...noBucket } = full;
  assert.match(run(noBucket), /FIREBASE_STORAGE_BUCKET is required/);
  // generated documents: real storage and a real signing key in production
  assert.match(run({ ...full, DOC_STORE: 'memory' }), /DOC_STORE=cloudinary is required in production/);
  const { DOC_SIGNING_SECRET: _s, ...noSigning } = full;
  assert.match(run(noSigning), /DOC_SIGNING_SECRET is required in production/);
  assert.notEqual(run({ ...full, DOC_SIGNING_SECRET: 'too-short' }), 'ok', 'a short signing key is refused');
  const { CLOUDINARY_URL: _c, ...noCloud } = full;
  assert.match(run(noCloud), /CLOUDINARY_URL \(or CLOUDINARY_CLOUD_NAME \+ CLOUDINARY_API_KEY \+ CLOUDINARY_API_SECRET\) is required/);
  assert.equal(run({ NODE_ENV: 'development' }), 'ok', 'local development needs none of this');
});

test('UPI app links: the QR\'s own payment (as the archived app), and only with a live payee', () => {
  const { upiLinks } = require('../src/loans/payments.service');
  const l = upiLinks('qr_Abc123XyZ', 216_667, { vpa: 'merchant.rzp@rxairtel', name: 'Speed Money' });
  const q = 'am=2166.67&cu=INR&mc=7338&mode=22&pa=merchant.rzp@rxairtel&pn=Speed%20Money&tn=Payment%20To%20Speed%20Money&tr=Abc123XyZqrv2';
  assert.deepEqual(l, { any: `upi://pay?${q}`, gpay: `tez://upi/pay?${q}`, phonepe: `phonepe://pay?${q}`, paytm: `paytmmp://pay?${q}` });
  assert.match(upiLinks('qr_x', 100, { vpa: 'a@b', name: 'N' }).any, /am=1\.00&/, 'rupees with two decimals');
  assert.equal(upiLinks('qr_x', 100, null), null, 'no payee: QR only');
  assert.equal(upiLinks(null, 100, { vpa: 'a@b', name: 'N' }), null, 'no QR: nothing to pay into');

  // the payee is the LIVE merchant: links exist only with live keys (a test QR's reference on a live payee would move real money)
  const payee = (env) => JSON.parse(execFileSync(process.execPath, ['-e', "process.stdout.write(JSON.stringify(require('./src/config').payments.upiPayee))"], {
    cwd: path.join(__dirname, '..'), env: { PATH: process.env.PATH, ...env }, stdio: 'pipe',
  }).toString());
  const rzp = { PAYMENT_GATEWAY: 'razorpay', RAZORPAY_KEY_SECRET: 's'.repeat(20), RAZORPAY_WEBHOOK_SECRET: 'w'.repeat(20), UPI_PAYEE_VPA: 'merchant.rzp@rxairtel' };
  const prod = { NODE_ENV: 'production', PII_KEYS: JSON.stringify({ 1: crypto.randomBytes(32).toString('base64') }), PII_ACTIVE_KEY: '1', FILE_STORE: 'firebase', FIREBASE_STORAGE_BUCKET: 'b.appspot.com', DOC_STORE: 'cloudinary', CLOUDINARY_URL: 'cloudinary://key:secret@demo', DOC_SIGNING_SECRET: 'd'.repeat(40) };
  assert.deepEqual(payee({ ...prod, ...rzp, RAZORPAY_KEY_ID: 'rzp_live_x', UPI_PAYEE_NAME: 'Speed Money' }), { vpa: 'merchant.rzp@rxairtel', name: 'Speed Money' });
  assert.equal(payee({ NODE_ENV: 'development', ...rzp, RAZORPAY_KEY_ID: 'rzp_test_x' }), null);
  assert.equal(payee({ NODE_ENV: 'test', UPI_PAYEE_VPA: 'merchant.rzp@rxairtel' }), null, 'fake gateway');
});
