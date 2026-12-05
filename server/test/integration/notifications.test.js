// Phase 3 M9 (server side): inboxes, push-token lifecycle, the notification matrix, due-soon / overdue reminders.
// Push delivery itself: pushDelivery.test.js (and functions/test). Run via: npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq, idem } = require('../helpers/emu');
const L = require('../helpers/loans');

const TOKEN = () => `fcm-${uniq('t')}-${'x'.repeat(40)}`;

test('notifications: inboxes, push tokens, matrix events, reminders', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, agent, db } = h;
  const A = await admin('admin', `ntf-a-${uniq('x')}@loan-test.in`);
  const B = await admin('admin', `ntf-b-${uniq('x')}@loan-test.in`);
  const product = await L.newProduct(h, A);
  const jobs = require('../../src/jobs');
  const types = async (path) => (await db().collection(path).get()).docs.map((d) => d.data().type);
  const adminInbox = async (loanId) => (await db().collection('admin_inbox').where('requestId', '==', loanId).get()).docs.map((d) => d.data().type);
  const active = async (c) => L.activeLoan(h, { starter: A, confirmer: B, verifier: A }, c, product.productId);

  await t.test('matrix: the customer hears about every step, admins about the payout', async () => {
    const c = await customer(uniq('nm'));
    const loanId = await active(c);
    const mine = await types(`users/${c.uid}/notifications`);
    for (const ty of ['loan_submitted', 'loan_approved', 'bank_verified', 'esign_completed', 'disbursement_started', 'loan_disbursed']) assert.ok(mine.includes(ty), ty);
    for (const ty of ['loan_submitted', 'esign_completed', 'loan_disbursed']) assert.ok((await adminInbox(loanId)).includes(ty), `admin ${ty}`);
  });

  await t.test('customer inbox: newest first, unread count, mark read by id or all, never someone else\'s', async () => {
    const c = await customer(uniq('ni')); const other = await customer(uniq('no'));
    await L.applied(h, c, product.productId);
    const list = expect(await api('GET', '/api/notifications', { token: c.token }), 200);
    assert.equal(list.unread, 1);
    assert.deepEqual(Object.keys(list.notifications[0]).sort(), ['body', 'createdAt', 'id', 'read', 'requestId', 'title', 'type']);
    const id = list.notifications[0].id;
    expect(await api('POST', '/api/notifications/read', { token: other.token, body: { ids: [id] } }), 404, 'NOT_FOUND');
    expect(await api('POST', '/api/notifications/read', { token: c.token, body: {} }), 400, 'VALIDATION_ERROR');
    expect(await api('POST', '/api/notifications/read', { token: c.token, body: { ids: [id] } }), 200);
    assert.equal(expect(await api('GET', '/api/notifications', { token: c.token }), 200).unread, 0);
    expect(await api('GET', '/api/notifications'), 401);
    const ag = await agent(uniq('agt_ni'));
    expect(await api('GET', '/api/notifications', { token: ag.token }), 403, 'FORBIDDEN');
  });

  await t.test('push tokens: per device, validated, capped, removed on sign-out and on erasure', async () => {
    const c = await customer(uniq('nt'));
    const reg = (who, path, token, platform = 'android') => api('POST', path, { token: who.token, body: { token, platform } });
    const tokens = async (p) => (await db().collection(p).get()).docs.map((d) => d.data());
    for (const bad of [{ token: 'short', platform: 'android' }, { token: TOKEN(), platform: 'symbian' }, { token: `${TOKEN()} spaces`, platform: 'ios' }, { token: TOKEN() }]) {
      expect(await api('POST', '/api/notifications/push-token', { token: c.token, body: bad }), 400, 'VALIDATION_ERROR');
    }
    const t1 = TOKEN();
    expect(await reg(c, '/api/notifications/push-token', t1), 200);
    expect(await reg(c, '/api/notifications/push-token', t1, 'android'), 200); // same device again: one record
    const stored = await tokens(`users/${c.uid}/fcm_tokens`);
    assert.equal(stored.length, 1);
    assert.deepEqual([stored[0].token, stored[0].ownerKind, stored[0].ownerId], [t1, 'customer', c.uid]);
    for (let i = 0; i < 11; i += 1) expect(await reg(c, '/api/notifications/push-token', TOKEN(), 'ios'), 200);
    assert.equal((await tokens(`users/${c.uid}/fcm_tokens`)).length, 10, 'at most 10 devices');
    const last = TOKEN();
    expect(await reg(c, '/api/notifications/push-token', last), 200);
    expect(await api('DELETE', '/api/notifications/push-token', { token: c.token, body: { token: last } }), 200);
    assert.ok(!(await tokens(`users/${c.uid}/fcm_tokens`)).some((x) => x.token === last));

    // staff: sign-out removes every device
    const email = `${uniq('ntf')}@loan-test.in`;
    const adminId = await require('../../src/admin/admin.repository').create({ email, name: 'Push Admin', role: 'support', passwordRecord: await require('../../src/lib/passwordHasher').hash('Push-Admin-Pass-1') });
    const at = await h.signIn(expect(await api('POST', '/api/admin/auth/login', { body: { email, password: 'Push-Admin-Pass-1' } }), 200).customToken);
    expect(await reg({ token: at }, '/api/admin/push-token', TOKEN(), 'web'), 200);
    assert.equal((await tokens(`admins/${adminId}/fcm_tokens`)).length, 1);
    expect(await api('POST', '/api/admin/auth/logout', { token: at }), 204);
    assert.equal((await tokens(`admins/${adminId}/fcm_tokens`)).length, 0);
    const ag = await agent(uniq('agt_nt'));
    expect(await reg(ag, '/api/agent/push-token', TOKEN()), 200);
    expect(await api('POST', '/api/agent/auth/logout', { token: ag.token }), 204);
    assert.equal((await tokens(`agents/${ag.uid}/fcm_tokens`)).length, 0);

    // archiving removes the customer's push tokens along with their sign-in
    expect(await api('POST', `/api/admin/users/${c.uid}/archive`, { token: A.token, body: { reason: 'Customer asked to close the account', confirm: 'ARCHIVE' } }), 200);
    assert.equal((await tokens(`users/${c.uid}/fcm_tokens`)).length, 0);
  });

  await t.test('agents: told about payments they did not take, closures, due-soon and overdue; admins about collections', async () => {
    const ag = await agent(uniq('agt_nm'));
    const c = await customer(uniq('na'));
    const loanId = await active(c);
    expect(await api('POST', `/api/admin/loans/${loanId}/assign-agent`, { token: A.token, body: { agentId: ag.uid } }), 200);
    const agentTypes = () => types(`agents/${ag.uid}/notifications`);

    expect(await api('POST', `/api/admin/loans/${loanId}/payments`, { token: A.token, body: { amountPaise: 1000, channel: 'upi', reference: uniq('UPI').toUpperCase().padEnd(12, 'X') } }), 201);
    assert.deepEqual((await agentTypes()).filter((x) => x === 'payment_received').length, 1, 'office payment → agent told');
    expect(await api('POST', '/api/agent/collections', { token: ag.token, headers: idem(), body: { loanId, cashPaise: 2000 } }), 201);
    assert.deepEqual((await agentTypes()).filter((x) => x === 'payment_received').length, 1, 'their own collection → no echo');
    assert.ok((await adminInbox(loanId)).includes('agent_collection'));

    // due soon: once per due date, whatever the number of runs
    const due = (await db().doc(`loans/${loanId}`).get()).data().summary.nextDueDate;
    const at = (day, plusDays) => new Date(new Date(`${day}T06:00:00+05:30`).getTime() + plusDays * 864e5);
    await jobs.dueSoonScan(at(due, -5));
    assert.ok(!(await agentTypes()).includes('payment_due_soon'), 'not yet: outside the reminder window');
    await jobs.dueSoonScan(at(due, -2));
    await jobs.dueSoonScan(at(due, -1));
    assert.equal((await types(`users/${c.uid}/notifications`)).filter((x) => x === 'payment_due_soon').length, 1, 'one reminder per due date');
    assert.equal((await agentTypes()).filter((x) => x === 'payment_due_soon').length, 1);
    assert.equal((await db().doc(`loans/${loanId}`).get()).data().dueReminderFor, due);

    await jobs.markOverdue(at(due, 1));
    assert.ok((await agentTypes()).includes('payment_overdue'));
    assert.ok((await adminInbox(loanId)).includes('payment_overdue'));

    const left = (await db().doc(`loans/${loanId}`).get()).data().summary.outstandingPaise;
    expect(await api('POST', `/api/admin/loans/${loanId}/payments`, { token: A.token, body: { amountPaise: left, channel: 'bank_transfer', reference: uniq('NEFT').toUpperCase().padEnd(12, 'X') } }), 201);
    assert.ok((await agentTypes()).includes('loan_closed'));
    assert.ok((await adminInbox(loanId)).includes('loan_closed'));
    const inbox = expect(await api('GET', '/api/agent/notifications', { token: ag.token }), 200);
    assert.ok(inbox.unread >= 5);
    expect(await api('POST', '/api/agent/notifications/read', { token: ag.token, body: { all: true } }), 200);
    assert.equal(expect(await api('GET', '/api/agent/notifications', { token: ag.token }), 200).unread, 0);
  });

  await t.test('no notification text carries personal data', async () => {
    const snap = await db().collectionGroup('notifications').limit(500).get();
    const texts = snap.docs.map((d) => `${d.data().title} ${d.data().body}`);
    L.assertNoLeak(texts, ['Priya', 'Sharma', '+91', '₹', L.AADHAAR, L.PAN]);
  });
});
