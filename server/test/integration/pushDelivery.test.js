// Phone pushes sent by the API server (src/notifications/pushDelivery.js), against the Firestore emulator with a fake
// FCM. Run via: npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');
const { EMU, setup, uniq } = require('../helpers/emu');

test('push.js is one file kept in two packages (server/ and functions/ deploy separately)', () => {
  const read = (p) => fs.readFileSync(path.join(__dirname, '../..', p), 'utf8').replace(/\r\n/g, '\n');
  assert.equal(read('src/notifications/push.js'), read('../functions/src/push.js'), 'copy server/src/notifications/push.js over functions/src/push.js');
});

test('server push: each new notification is pushed once; recent ones are caught up, old ones never', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { db } = h;
  const { notifyCustomer, notifyAdmins } = require('../../src/lib/notify');
  const pushTokens = require('../../src/lib/pushTokens');
  const pushDelivery = require('../../src/notifications/pushDelivery');

  const sent = [];
  const messaging = { sendEachForMulticast: async (m) => { sent.push(m); return { responses: m.tokens.map(() => ({ success: true })) }; } };
  const c = await h.customer(uniq('pd'));
  const custToken = `fcm-${uniq('c')}-${'x'.repeat(40)}`;
  await pushTokens.register('customer', c.uid, { token: custToken, platform: 'android' });
  const adm = await h.admin('support', `pd-${uniq('a')}@loan-test.in`);
  const admToken = `fcm-${uniq('a')}-${'x'.repeat(40)}`;
  await pushTokens.register('admin', adm.adminId, { token: admToken, platform: 'android' });

  const inbox = db().collection(`users/${c.uid}/notifications`);
  await inbox.add({ type: 'loan_approved', requestId: 'SMLOLD', createdAt: new Date(Date.now() - pushDelivery.CATCH_UP_MS - 60e3) });
  const note = (requestId) => ({ type: 'loan_approved', requestId, title: 'Private text', body: 'Private text' });
  await db().runTransaction(async (tx) => notifyCustomer(tx, c.uid, note('SMLBEFORE'))); // written while no server listened

  const logs = [];
  const log = { error: (m) => logs.push(m) };
  const stops = [pushDelivery.start({ messaging, log }), pushDelivery.start({ messaging, log })]; // two server instances
  t.after(() => stops.forEach((s) => s()));
  await db().runTransaction(async (tx) => notifyCustomer(tx, c.uid, note('SMLAFTER')));
  const adminReq = uniq('SMLADM');
  await db().runTransaction(async (tx) => notifyAdmins(tx, { type: 'kyc_submitted', requestId: adminReq, title: 'x', body: 'y' }));

  // Admin pushes go to every active admin, and other test files write admin notifications too: match on our request id.
  const toCustomer = () => sent.filter((m) => m.tokens.includes(custToken));
  const toAdmin = () => sent.filter((m) => m.tokens.includes(admToken) && m.data.requestId === adminReq);
  const done = async () => {
    const paths = (await inbox.where('requestId', 'in', ['SMLBEFORE', 'SMLAFTER']).get()).docs.map((d) => d.ref.path);
    const adminDoc = (await db().collection('admin_inbox').where('requestId', '==', adminReq).get()).docs[0];
    const receipts = await Promise.all([...paths, adminDoc.ref.path].map((p) => db().collection('push_receipts').where('path', '==', p).get()));
    return receipts.every((r) => r.docs[0]?.data().status === 'sent');
  };
  for (let i = 0; i < 200 && !(await done()); i += 1) await new Promise((r) => { setTimeout(r, 50); });

  assert.ok(await done(), `receipts not finished; logs: ${logs.join(' | ')}`);
  assert.deepEqual(toCustomer().map((m) => m.data.requestId).sort(), ['SMLAFTER', 'SMLBEFORE'], 'once each, even with two instances; never the old one');
  assert.equal(toAdmin().length, 1);
  assert.equal(toAdmin()[0].data.link, `/admin/loans/${adminReq}`);
  assert.ok(!JSON.stringify(toCustomer()).includes('Private text'), 'push carries a generic text, not the stored one');
  assert.deepEqual(logs, []);
});
