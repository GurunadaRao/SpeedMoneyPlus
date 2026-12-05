// Local E2E seed: staff, an agent, products and 10 customers whose loans sit at every lifecycle stage. Emulator only.
// Needs the dev server running with ALLOW_DEV_OTP_BYPASS=true (e-sign OTP 123456) and the same FILE_STORE as the server:
//   FIRESTORE_EMULATOR_HOST=127.0.0.1:8180 FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9199 FILE_STORE=cloudinary \
//   DEV_PUBLIC_URL=http://127.0.0.1:8860 node --env-file=.env scripts/seed-e2e.js
// Every step goes through the real API (same path the apps take), so the data is what the apps would have produced.
const crypto = require('node:crypto');
const zlib = require('node:zlib');
if (!process.env.FIRESTORE_EMULATOR_HOST || !process.env.FIREBASE_AUTH_EMULATOR_HOST) throw new Error('emulator only');
const { auth, db } = require('../src/config/firebase');
const adminRepo = require('../src/admin/admin.repository');
const hasher = require('../src/lib/passwordHasher');
const verhoeff = require('../src/lib/verhoeff');
const { getFileStore } = require('../src/loans/filestore');
const loanJobs = require('../src/loans/jobs');
const { applyLateFees } = require('../src/loans/adjustments.service');

const BASE = process.env.SEED_API || 'http://127.0.0.1:8860';
const STAFF_PW = 'Blue-Mango-Train-42';
const CUSTOMER_PW = 'Customer@12345678'; // every seeded customer, emulator only
const STAFF = [
  { email: 'admin@sm.in', name: 'Asha Rao', role: 'super_admin', password: 'Admin@12345678' },
  { email: 'ops1@sm.in', name: 'Kiran Ops', role: 'admin' },
  { email: 'ops2@sm.in', name: 'Lata Ops', role: 'admin' },
  { email: 'uw@sm.in', name: 'Uday Writer', role: 'underwriter' },
  { email: 'support@sm.in', name: 'Sana Help', role: 'support' },
];
const AGENT = { email: 'agent@sm.in', name: 'Suresh Kumar', phone: '9800000001', password: STAFF_PW };

// [first, last, stage]
const CUSTOMERS = [
  ['Aarav', 'Mehta', 'applied'], ['Diya', 'Iyer', 'kyc_submitted'], ['Kabir', 'Singh', 'rejected'],
  ['Meera', 'Nair', 'approved'], ['Rohan', 'Das', 'bank_verified'], ['Sneha', 'Patil', 'signed'],
  ['Vikram', 'Reddy', 'active'], ['Ananya', 'Gupta', 'active_paying'], ['Arjun', 'Verma', 'overdue'], ['Pooja', 'Joshi', 'closed'],
];

const key = () => `seed_${crypto.randomBytes(12).toString('hex')}`;
async function api(method, path, { token, body, headers } = {}) {
  const r = await fetch(BASE + path, {
    method,
    headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}), ...headers },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await r.text();
  if (!r.ok) throw new Error(`${method} ${path} → ${r.status} ${text}`);
  return text ? JSON.parse(text) : {};
}
async function signIn(customToken) {
  const r = await fetch(`http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}/identitytoolkit.googleapis.com/v1/accounts:signInWithCustomToken?key=fake`,
    { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ token: customToken, returnSecureToken: true }) });
  return (await r.json()).idToken;
}

// A real (viewable) PNG: solid colour, so admin KYC viewers show an image rather than a broken file.
function png(rgb, w = 64, h = 40) {
  const crc = (b) => { let c = ~0; for (const x of b) { c ^= x; for (let k = 0; k < 8; k++) c = (c >>> 1) ^ (0xedb88320 & -(c & 1)); } return ~c >>> 0; };
  const chunk = (type, data) => { const t = Buffer.from(type); const len = Buffer.alloc(4); len.writeUInt32BE(data.length); const c = Buffer.alloc(4); c.writeUInt32BE(crc(Buffer.concat([t, data]))); return Buffer.concat([len, t, data, c]); };
  const ihdr = Buffer.alloc(13); ihdr.writeUInt32BE(w, 0); ihdr.writeUInt32BE(h, 4); ihdr.set([8, 2, 0, 0, 0], 8);
  const row = Buffer.concat([Buffer.from([0]), Buffer.alloc(w * 3).map((_, i) => rgb[i % 3])]);
  return Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), chunk('IHDR', ihdr), chunk('IDAT', zlib.deflateSync(Buffer.concat(Array(h).fill(row)))), chunk('IEND', Buffer.alloc(0))]);
}
const pdf = (title) => Buffer.from(`%PDF-1.4\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj 2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj 3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 144]/Contents 4 0 R/Resources<</Font<</F1<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>>>>>>>endobj 4 0 obj<</Length 60>>stream\nBT /F1 14 Tf 20 70 Td (${title}) Tj ET\nendstream endobj\ntrailer<</Root 1 0 R>>\n%%EOF`);

// Made-up identifiers (structurally valid, not real people), unique per customer so dedupe/fraud rules don't merge them.
const aadhaar = (i) => { const base = `9${String(4105705000 + i * 7919).padStart(10, '0')}`; return base + verhoeff.checkDigit(base); };
const pan = (i) => `ABCP${'ABCDEFGHIJ'[i]}${String(1000 + i * 37).padStart(4, '0')}${'FGHJKLMNPQ'[i]}`; // 4th letter P = individual

async function staffToken(s) {
  const password = s.password || STAFF_PW;
  const found = await adminRepo.findByEmail(s.email).catch(() => null);
  if (!found?.admin) await adminRepo.create({ email: s.email, name: s.name, role: s.role, passwordRecord: await hasher.hash(password) });
  return signIn((await api('POST', '/api/admin/auth/login', { body: { email: s.email, password } })).customToken);
}

async function main() {
  const [sa, ops1, ops2, uw] = await Promise.all(STAFF.map(staffToken)).then((t) => t.slice(0, 4));
  console.log('+ staff ready');

  const products = (await api('GET', '/api/admin/loan-products', { token: sa })).products ?? [];
  if (!products.some((p) => p.status === 'live')) throw new Error('no live products: run `npm run seed:products` first');
  const product = products.find((p) => p.title === 'Salary Advance' && p.status === 'live') || products.find((p) => p.status === 'live');

  let agentId = (await require('../src/agent/agent.repository').findByEmail(AGENT.email))?.agent?.agentId;
  if (!agentId) agentId = (await api('POST', '/api/admin/agents', { token: ops1, body: AGENT })).agentId;
  const agent = await signIn((await api('POST', '/api/agent/auth/login', { body: { email: AGENT.email, password: AGENT.password } })).customToken);
  console.log(`+ agent ${AGENT.email} (${agentId})`);

  const out = [];
  for (const [i, [first, last, stage]] of CUSTOMERS.entries()) {
    // Customer ID in the real format (SMC + 9), derived from the name so a re-run finds the same customer.
    const uid = `SMC${Array.from(crypto.createHash('sha256').update(first).digest().subarray(0, 9), (b) => '0123456789ABCDEFGHJKMNPQRSTVWXYZ'[b & 31]).join('')}`;
    const phone = `+9190000000${String(i).padStart(2, '0')}`;
    if ((await db().collection('loans').where('uid', '==', uid).limit(1).get()).size) { console.log(`= ${first}: already seeded`); continue; }
    const now = new Date();
    // Email + password so the app can sign in as this customer (the seeded phones are fake: no SMS reaches them).
    await auth().createUser({ uid, phoneNumber: phone, email: `${first.toLowerCase()}@example.in`, password: CUSTOMER_PW, displayName: `${first} ${last}` })
      .catch((e) => { if (e.code !== 'auth/uid-already-exists') throw e; });
    await auth().setCustomUserClaims(uid, { role: 'customer' });
    await db().doc(`users/${uid}`).set({
      uid, role: 'customer', accountStatus: 'pending_kyc', phone, firstName: first, lastName: last, dob: `199${i}-0${(i % 9) + 1}-1${i}`,
      email: `${first.toLowerCase()}@example.in`, onboardingCompletedAt: now, createdAt: now, updatedAt: now,
    });
    const tok = await signIn(await auth().createCustomToken(uid, { role: 'customer' }));
    const L = (p) => `/api/loans/${p}`;
    const A = (p) => `/api/admin/loans/${p}`;

    const principalPaise = [10000, 25000, 50000, 15000, 20000, 30000, 40000, 25000, 35000, 10000][i] * 100;
    const loan = await api('POST', '/api/loans', { token: tok, headers: { 'Idempotency-Key': key() }, body: {
      productId: product.productId, principalPaise, tenureMonths: 6, frequency: 'monthly', employmentType: i % 3 ? 'salaried' : 'self_employed',
      monthlyIncomePaise: (30000 + i * 5000) * 100, employerName: `${last} Traders Pvt Ltd`, employerAddress: `${10 + i} MG Road, Pune`,
      nominee: { name: `Ravi ${last}`, phone: `98765012${String(i).padStart(2, '0')}`, relationship: 'spouse' },
    } });
    const id = loan.loanId;
    const row = { name: `${first} ${last}`, phone, stage, loanId: id };
    out.push(row);
    if (stage === 'applied') continue;

    const up = async (kind, bytes, mime) => {
      const s = await api('POST', L(`${id}/uploads/sign`), { token: tok, body: { kind, mime, sizeBytes: bytes.length } });
      await getFileStore().put(s.fileRef, bytes);
      return { fileRef: s.fileRef };
    };
    await api('POST', L(`${id}/kyc`), { token: tok, body: { aadhaarNumber: aadhaar(i), panNumber: pan(i), documents: {
      aadhaar: await up('aadhaar', png([30, 90, 200]), 'image/png'), pan: await up('pan', png([200, 140, 30]), 'image/png'),
      selfie: await up('selfie', png([120, 120, 120]), 'image/png'), signature: await up('signature', png([20, 20, 20]), 'image/png'),
    } } });
    if (stage === 'kyc_submitted') continue;
    if (stage === 'rejected') { await api('POST', A(`${id}/reject`), { token: uw, body: { remarks: 'Income could not be verified from the documents provided.' } }); continue; }

    await api('POST', A(`${id}/approve`), { token: sa, body: {} });
    if (stage === 'approved') continue;
    await api('POST', L(`${id}/bank`), { token: tok, body: { accountHolderName: `${first} ${last}`, accountNumber: `501001234${String(56000 + i)}`, ifsc: 'HDFC0001234' } });
    await api('POST', A(`${id}/verify-bank`), { token: sa, body: {} });
    if (stage === 'bank_verified') continue;

    const { kfsHash } = await api('POST', L(`${id}/emi-start`), { token: tok, body: { start: 'next_month' } });
    const { proofId } = await api('POST', L(`${id}/esign/start`), { token: tok, body: { kfsHash } });
    await api('POST', L(`${id}/esign/verify`), { token: tok, body: { kfsHash, proofId, otp: '123456' } });
    if (stage === 'signed') continue;

    const net = (await api('GET', L(id), { token: tok })).quote.netDisbursalPaise;
    await api('POST', A(`${id}/disbursement/start`), { token: ops1, body: {} });
    await api('POST', A(`${id}/disbursement/confirm`), { token: ops2, body: { utr: `UTR${Date.now()}${i}`, amountPaise: net } });
    await api('POST', A(`${id}/assign-agent`), { token: ops1, body: { agentId } });

    const collectNext = async () => {
      const due = (await api('GET', A(id), { token: uw })).schedule.find((s) => s.status !== 'paid');
      if (!due) return false;
      await api('POST', '/api/agent/collections', { token: agent, headers: { 'Idempotency-Key': key() }, body: { loanId: id, cashPaise: due.duePaise - due.paidPaise } });
      return true;
    };
    if (stage === 'active_paying') { await collectNext(); await collectNext(); }
    if (stage === 'closed') while (await collectNext()); // eslint-disable-line no-empty
    if (stage === 'overdue') {
      // Pretend the loan started ~3 months ago: move every due date back 90 days, then run the nightly jobs.
      const inst = await db().collection(`loan_schedules/${id}/installments`).orderBy('n').get();
      const back = (d) => new Date(new Date(`${d}T00:00:00Z`).getTime() - 90 * 864e5).toISOString().slice(0, 10);
      for (const d of inst.docs) await d.ref.update({ dueDate: back(d.data().dueDate) });
      await db().doc(`loans/${id}`).update({ 'summary.nextDueDate': back(inst.docs[0].data().dueDate) });
      console.log(`  overdue: ${await loanJobs.markOverdue()} marked, late fees: ${await applyLateFees()}`);
    }
    if (stage === 'active') {
      // Admin-only notary paper under this customer.
      const bytes = pdf(`Affidavit - ${first} ${last}`);
      const s = await api('POST', `/api/admin/customers/${uid}/notary/sign`, { token: sa, body: { mime: 'application/pdf', sizeBytes: bytes.length } });
      await getFileStore().put(s.fileRef, bytes);
      await api('POST', `/api/admin/customers/${uid}/notary`, { token: sa, body: { docId: s.docId, fileRef: s.fileRef, title: 'Affidavit of address', category: 'affidavit', note: 'Seeded for E2E' } });
    }
    console.log(`+ ${row.name}: ${stage} (${id})`);
  }
  console.table(out);
}

main().then(() => process.exit(0), (e) => { console.error(e.message); process.exit(1); });
