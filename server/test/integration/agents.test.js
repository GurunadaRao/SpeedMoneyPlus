// Phase 3 M2: staff + agent accounts, agent sign-in, assignment history, agent loan access, collections (cash, online,
// mixed, carry-forward), admin agent views. Run via: npm run test:emu
const crypto = require('node:crypto');
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq, idem } = require('../helpers/emu');
const L = require('../helpers/loans');

const PW = 'Field-Agent-Pass-9';
const sign = (secret, buf) => crypto.createHmac('sha256', secret).update(buf).digest('hex');
// Firebase keeps revocation times in whole seconds: a token minted in the same second as a revoke is not "before" it.
const pastSecond = () => new Promise((r) => setTimeout(r, 1100));
const randomPhone = () => `98${String(Math.floor(Math.random() * 1e8)).padStart(8, '0')}`;

test('agents: accounts, assignment, field access, collections', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, db, config, signIn } = h;
  Object.assign(config, { devOtpBypass: true });
  Object.assign(config.policy, { otpResendCooldownSec: 0, otpMaxPerHour: 100000 });
  const sa = await admin('super_admin');
  const A = await admin('admin', `agt-a-${uniq('x')}@loan-test.in`);
  const B = await admin('admin', `agt-b-${uniq('x')}@loan-test.in`);
  const uw = await admin('underwriter');
  const sup = await admin('support');
  const product = await L.newProduct(h, A);

  const adminLogin = (email, password) => api('POST', '/api/admin/auth/login', { body: { email, password } });
  const agentLogin = (email, password) => api('POST', '/api/agent/auth/login', { body: { email, password } });
  const newAgent = async (over = {}) => {
    const email = `${uniq('field')}@agents.test`;
    const out = expect(await api('POST', '/api/admin/agents', { token: A.token, body: { email, name: 'Suresh Kumar', phone: randomPhone(), password: PW, ...over } }), 201);
    const login = expect(await agentLogin(email, PW), 200);
    return { ...out, email, uid: out.agentId, token: await signIn(login.customToken) };
  };
  // ₹10,000 / 6 months monthly → ₹13,000 = 4 × 216,667 + 2 × 216,666 paise. With an OTP-verified referrer.
  async function activeLoan() {
    const c = await customer(uniq('ac'));
    const referrer = randomPhone();
    const { referralId } = expect(await api('POST', '/api/referrals/start', { token: c.token, body: { name: 'Ravi Kumar', phone: referrer } }), 201);
    expect(await api('POST', '/api/referrals/verify', { token: c.token, body: { referralId, otp: '123456' } }), 200);
    const loanId = await L.activeLoan(h, { starter: A, confirmer: B, verifier: A }, c, product.productId, { referralId });
    return { c, loanId, referrer: `+91${referrer}` };
  }
  const assign = (loanId, body, who = A) => api('POST', `/api/admin/loans/${loanId}/assign-agent`, { token: who.token, body });
  const schedule = async (loanId) => expect(await api('GET', `/api/admin/loans/${loanId}`, { token: uw.token }), 200).schedule;

  await t.test('staff accounts: super_admin only; strong passwords; no self-change; suspension and new passwords end sessions', async () => {
    const email = `${uniq('staff')}@loan-test.in`;
    const body = { email, name: 'Meera Nair', role: 'support', password: 'Staff-Pass-12345' };
    for (const who of [A, uw, sup]) expect(await api('POST', '/api/admin/staff', { token: who.token, body }), 403, 'FORBIDDEN');
    expect(await api('POST', '/api/admin/staff', { token: sa.token, body: { ...body, password: 'short' } }), 422, 'WEAK_PASSWORD');
    expect(await api('POST', '/api/admin/staff', { token: sa.token, body: { ...body, role: 'god' } }), 400, 'VALIDATION_ERROR');
    const made = expect(await api('POST', '/api/admin/staff', { token: sa.token, body }), 201);
    assert.deepEqual([made.role, made.status], ['support', 'active']);
    expect(await api('POST', '/api/admin/staff', { token: sa.token, body }), 409, 'EMAIL_IN_USE');
    assert.ok(expect(await api('GET', '/api/admin/staff', { token: sa.token }), 200).admins.some((a) => a.adminId === made.adminId));

    const tok = await signIn(expect(await adminLogin(email, body.password), 200).customToken);
    expect(await api('GET', '/api/admin/loan-products', { token: tok }), 200);
    expect(await api('POST', '/api/admin/loan-products', { token: tok, headers: idem(), body: {} }), 403, 'FORBIDDEN'); // support

    const role = (id, r, who = sa) => api('POST', `/api/admin/staff/${id}/role`, { token: who.token, body: { role: r } });
    assert.equal(expect(await role(made.adminId, 'underwriter'), 200).role, 'underwriter');
    expect(await role(sa.adminId, 'support'), 409, 'CANNOT_CHANGE_SELF');
    expect(await role('no-such-admin-1', 'support'), 404, 'NOT_FOUND');

    const status = (id, s) => api('POST', `/api/admin/staff/${id}/status`, { token: sa.token, body: { status: s, reason: 'Left the company for now' } });
    expect(await status(made.adminId, 'suspended'), 200);
    expect(await api('GET', '/api/admin/loan-products', { token: tok }), 401); // the next call is refused
    expect(await adminLogin(email, body.password), 403, 'ACCOUNT_DISABLED');
    expect(await status(made.adminId, 'active'), 200);
    const tok2 = await signIn(expect(await adminLogin(email, body.password), 200).customToken);
    await pastSecond();
    expect(await api('POST', `/api/admin/staff/${made.adminId}/password`, { token: sa.token, body: { password: 'Brand-New-Pass-77' } }), 200);
    expect(await api('GET', '/api/admin/loan-products', { token: tok2 }), 401, undefined); // sessions revoked
    expect(await adminLogin(email, body.password), 401, 'INVALID_CREDENTIALS');
    expect(await adminLogin(email, 'Brand-New-Pass-77'), 200);
    const types = (await db().collection('audit_events').where('meta.adminId', '==', made.adminId).get()).docs.map((d) => d.data().type);
    for (const ty of ['admin_role_changed', 'admin_suspended', 'admin_reactivated', 'admin_password_set']) assert.ok(types.includes(ty), ty);
  });

  await t.test('agent accounts: created by admins, password sign-in, suspension and password reset end sessions', async () => {
    const email = `${uniq('field')}@agents.test`;
    const body = { email, name: 'Ravi Patil', phone: '98450 12345', password: PW };
    for (const who of [uw, sup]) expect(await api('POST', '/api/admin/agents', { token: who.token, body }), 403, 'FORBIDDEN');
    expect(await api('POST', '/api/admin/agents', { token: A.token, body: { ...body, phone: '12345' } }), 400, 'VALIDATION_ERROR');
    const ag = expect(await api('POST', '/api/admin/agents', { token: A.token, body }), 201);
    assert.match(ag.agentId, /^agt_[a-f0-9]{24}$/);
    assert.deepEqual([ag.phoneMasked, ag.status, ag.cashInHandPaise], ['XXXXXX2345', 'active', 0]);
    expect(await api('POST', '/api/admin/agents', { token: A.token, body }), 409, 'EMAIL_IN_USE');
    const stored = (await db().doc(`agents/${ag.agentId}`).get()).data();
    assert.equal(stored.phone, '+919845012345');
    assert.ok(!JSON.stringify(stored).includes(PW) && !('hash' in stored), 'no password material on the profile');

    expect(await agentLogin(email, 'Wrong-Pass-123'), 401, 'INVALID_CREDENTIALS');
    expect(await agentLogin('nobody@agents.test', PW), 401, 'INVALID_CREDENTIALS');
    expect(await adminLogin(email, PW), 401, 'INVALID_CREDENTIALS'); // an agent is not an admin
    const login = expect(await agentLogin(email, PW), 200);
    assert.deepEqual(Object.keys(login).sort(), ['agent', 'customToken']);
    const tok = await signIn(login.customToken);
    assert.equal(expect(await api('GET', '/api/agent/auth/me', { token: tok }), 200).agent.agentId, ag.agentId);
    expect(await api('GET', '/api/agent/portfolio', { token: tok }), 200);
    expect(await api('GET', '/api/admin/overview', { token: tok }), 403, 'FORBIDDEN');

    const status = (s) => api('POST', `/api/admin/agents/${ag.agentId}/status`, { token: A.token, body: { status: s, reason: 'Under investigation' } });
    expect(await status('suspended'), 200);
    expect(await api('GET', '/api/agent/portfolio', { token: tok }), 401);
    expect(await agentLogin(email, PW), 403, 'ACCOUNT_DISABLED');
    expect(await status('active'), 200);
    const tok2 = await signIn(expect(await agentLogin(email, PW), 200).customToken);
    // agent passwords have no strength rules: only 1–128 characters
    expect(await api('POST', `/api/admin/agents/${ag.agentId}/password`, { token: A.token, body: { password: '' } }), 400, 'VALIDATION_ERROR');
    expect(await api('POST', `/api/admin/agents/${ag.agentId}/password`, { token: A.token, body: { password: 'agent' } }), 200);
    expect(await agentLogin(email, 'agent'), 200);
    expect(await api('POST', '/api/admin/agents', { token: A.token, body: { email: `${uniq('ag')}@loan-test.in`, name: 'Ravi Agent', phone: randomPhone(), password: 'abc' } }), 201, undefined);
    await pastSecond();
    expect(await api('POST', `/api/admin/agents/${ag.agentId}/password`, { token: A.token, body: { password: 'Another-Field-Pass-3' } }), 200);
    expect(await api('GET', '/api/agent/portfolio', { token: tok2 }), 401);
    const tok3 = await signIn(expect(await agentLogin(email, 'Another-Field-Pass-3'), 200).customToken);
    await pastSecond();
    expect(await api('POST', '/api/agent/auth/logout', { token: tok3 }), 204);
    expect(await api('GET', '/api/agent/portfolio', { token: tok3 }), 401);
  });

  await t.test('assignment: one active agent per loan, full history, revoke with a reason, agents notified', async () => {
    const a1 = await newAgent(); const a2 = await newAgent();
    const { loanId } = await activeLoan();
    expect(await assign(loanId, { agentId: a1.uid }, uw), 403, 'FORBIDDEN');
    const first = expect(await assign(loanId, { agentId: a1.uid }), 200);
    assert.match(first.assignmentId, /^asg_[a-f0-9]{24}$/);
    assert.equal(expect(await assign(loanId, { agentId: a1.uid }), 200).assignmentId, first.assignmentId, 'idempotent');
    const second = expect(await assign(loanId, { agentId: a2.uid, reason: 'Moved to the north zone' }), 200);

    const hist = async (agentId, q = '') => expect(await api('GET', `/api/admin/agents/${agentId}/assignments${q}`, { token: sup.token }), 200).assignments;
    const [old] = await hist(a1.uid);
    assert.deepEqual([old.status, old.endReason, old.endedBy], ['revoked', 'Moved to the north zone', A.adminId]);
    assert.deepEqual((await hist(a2.uid, '?status=active')).map((x) => x.assignmentId), [second.assignmentId]);
    const loan = (await db().doc(`loans/${loanId}`).get()).data();
    assert.deepEqual([loan.assignedAgentId, loan.assignmentId], [a2.uid, second.assignmentId], 'the loan and the history agree');
    expect(await api('GET', `/api/agent/loans/${loanId}`, { token: a1.token }), 404, 'NOT_FOUND'); // no longer theirs
    const notes = async (who) => expect(await api('GET', '/api/agent/notifications', { token: who.token }), 200).notifications.map((n) => n.type);
    assert.deepEqual((await notes(a1)).sort(), ['loan_assigned', 'loan_unassigned']);
    assert.deepEqual(await notes(a2), ['loan_assigned']);

    expect(await assign(loanId, { agentId: null }), 400, 'VALIDATION_ERROR'); // removing needs a reason
    const revoke = (agentId, asg, body) => api('POST', `/api/admin/agents/${agentId}/assignments/${asg}/revoke`, { token: A.token, body });
    expect(await revoke(a1.uid, second.assignmentId, { reason: 'Wrong agent id' }), 404, 'NOT_FOUND'); // not a1's
    expect(await revoke(a2.uid, second.assignmentId, { reason: 'no' }), 400, 'VALIDATION_ERROR');
    assert.equal(expect(await revoke(a2.uid, second.assignmentId, { reason: 'Customer asked for office visits' }), 200).status, 'revoked');
    expect(await revoke(a2.uid, second.assignmentId, { reason: 'Customer asked for office visits' }), 409, 'ASSIGNMENT_NOT_ACTIVE');
    assert.equal((await db().doc(`loans/${loanId}`).get()).data().assignedAgentId, null);
    const audited = (await db().collection('audit_events').where('meta.loanId', '==', loanId).get()).docs.map((d) => d.data().type).filter((x) => x.startsWith('agent_'));
    assert.deepEqual(audited.sort(), ['agent_assigned', 'agent_assigned', 'agent_unassigned']);
  });

  await t.test('agent loan view: full contact numbers for calls, loan data, never documents or KYC; audited', async () => {
    const a1 = await newAgent(); const a2 = await newAgent();
    const { loanId, c, referrer } = await activeLoan();
    expect(await assign(loanId, { agentId: a1.uid }), 200);
    const v = expect(await api('GET', `/api/agent/loans/${loanId}`, { token: a1.token }), 200);
    const phone = (await db().doc(`users/${c.uid}`).get()).data().phone;
    assert.deepEqual(v.borrower, { name: 'Priya Sharma', phone, address: null }); // test customers have no address
    assert.deepEqual(v.nominee, { name: 'Rahul Sharma', relationship: 'spouse', phone: '+919876501234' });
    assert.deepEqual(v.referral, { phone: referrer });
    assert.equal(v.installments.length, 6);
    assert.equal(v.summary.outstandingPaise, 1_300_000);
    for (const k of ['kyc', 'bank', 'documents', 'uid', 'employment', 'checklist']) assert.ok(!(k in v), `${k} is not an agent's business`);
    L.assertNoLeak(v);
    const audits = (await db().collection('audit_events').where('type', '==', 'agent_contacts_viewed').where('uid', '==', a1.uid).get()).docs.map((d) => d.data().meta);
    assert.deepEqual(audits, [{ loanId, fields: ['borrowerPhone', 'nomineePhone', 'referralPhone'] }]);
    L.assertNoLeak(audits, [phone, '9876501234', referrer]);

    // with an address on file the agent sees it for visits (never KYC numbers or bank details); the view is audited
    await db().doc(`users/${c.uid}`).update({ address: { line1: '12 MG Road', city: 'Pune', state: 'MH', pincode: '411001', country: 'IN' } });
    const withAddress = expect(await api('GET', `/api/agent/loans/${loanId}`, { token: a1.token }), 200);
    assert.deepEqual(withAddress.borrower.address, { line1: '12 MG Road', line2: null, city: 'Pune', state: 'MH', pincode: '411001' });
    const again = (await db().collection('audit_events').where('type', '==', 'agent_contacts_viewed').where('uid', '==', a1.uid).get()).docs.map((d) => d.data().meta);
    assert.ok(again.some((m) => m.fields.includes('borrowerAddress')));

    expect(await api('GET', `/api/agent/loans/${loanId}`, { token: a2.token }), 404, 'NOT_FOUND');
    expect(await api('GET', `/api/agent/loans/ln_${'0'.repeat(24)}`, { token: a1.token }), 404, 'NOT_FOUND');
    expect(await api('GET', `/api/agent/loans/${loanId}`, { token: A.token }), 403, 'FORBIDDEN');
    expect(await api('GET', `/api/agent/loans/${loanId}`, { token: c.token }), 403, 'FORBIDDEN');
  });

  await t.test('collections: partial cash with the rest carried to next month; mixed cash + online; online only', async () => {
    const ag = await newAgent();
    const { loanId } = await activeLoan();
    expect(await assign(loanId, { agentId: ag.uid }), 200);
    const collect = (body, headers = idem(), who = ag) => api('POST', '/api/agent/collections', { token: who.token, body: { loanId, ...body }, headers });

    expect(await collect({ cashPaise: 1000 }, {}), 400, 'IDEMPOTENCY_KEY_REQUIRED');
    for (const bad of [{}, { cashPaise: 0, onlinePaise: 0 }, { cashPaise: -1 }, { cashPaise: 1.5 }, { cashPaise: 10, extra: 1 }, { cashPaise: 10, carryForward: 'yes' }]) {
      expect(await collect(bad), 400, 'VALIDATION_ERROR');
    }
    expect(await collect({ cashPaise: 1_000_000, onlinePaise: 300_001 }), 422, 'OVERPAYMENT'); // together more than is owed
    expect(await collect({ cashPaise: 100 }, idem(), await newAgent()), 404, 'NOT_FOUND'); // not theirs

    // 1. ₹1,000 cash on a ₹2,166.67 instalment; the rest (₹1,166.67) moves to instalment 2
    const H = idem();
    const c1 = expect(await collect({ cashPaise: 100_000, carryForward: true }, H), 201);
    assert.deepEqual(c1.carriedForward, { fromN: 1, toN: 2, amountPaise: 116_667 });
    assert.equal(c1.status, 'completed');
    assert.equal(c1.online, null);
    assert.match(c1.cash.receiptNo, /^RC[0-9A-Z]{13}$/);
    let s = await schedule(loanId);
    assert.deepEqual([s[0].duePaise, s[0].paidPaise, s[0].status, s[0].carriedOutPaise], [100_000, 100_000, 'paid', 116_667]);
    assert.deepEqual([s[1].duePaise, s[1].carriedInPaise], [216_667 + 116_667, 116_667]);
    assert.equal(s.reduce((x, i) => x + i.duePaise, 0), 1_300_000, 'the total owed never changes');
    assert.deepEqual(expect(await collect({ cashPaise: 100_000, carryForward: true }, H), 201), c1, 'a retry returns the same collection');
    expect(await collect({ cashPaise: 90_000, carryForward: true }, H), 422, 'IDEMPOTENCY_KEY_REUSED');
    assert.equal((await db().collection('loan_payments').where('loanId', '==', loanId).get()).size, 1, 'cash recorded once');
    assert.equal((await db().doc(`agents/${ag.uid}`).get()).data().cashInHandPaise, 100_000);
    assert.ok((await db().collection(`loan_timeline/${loanId}/events`).where('type', '==', 'carried_forward').get()).size === 1);
    expect(await collect({ cashPaise: 400_000, carryForward: true }), 422, 'NOTHING_TO_CARRY'); // covers the instalment: nothing left to move

    // 2. mixed: ₹1,000 cash + ₹2,000 online towards instalment 2 (now ₹3,333.34); the other ₹333.34 moves to instalment 3
    expect(await collect({ cashPaise: 133_334, onlinePaise: 200_000, carryForward: true }), 422, 'NOTHING_TO_CARRY'); // exactly covered
    const c2 = expect(await collect({ cashPaise: 100_000, onlinePaise: 200_000, carryForward: true }), 201);
    assert.equal(c2.status, 'awaiting_online');
    assert.deepEqual(c2.carriedForward, { fromN: 2, toN: 3, amountPaise: 33_334 });
    assert.deepEqual(Object.keys(c2.online).sort(), ['amountPaise', 'currency', 'gatewayOrderId', 'keyId', 'mode', 'orderId']);
    const order = (await db().doc(`payment_orders/${c2.online.orderId}`).get()).data();
    assert.deepEqual([order.agentId, order.collectionId, order.amountPaise], [ag.uid, c2.collectionId, 200_000]);
    // the customer pays on the agent's phone; Razorpay calls back
    const evt = JSON.stringify({ event: 'payment.captured', created_at: Math.floor(Date.now() / 1000), payload: { payment: { entity: { id: uniq('pay_').padEnd(20, 'x'), order_id: c2.online.gatewayOrderId, amount: 200_000, status: 'captured' } } } });
    const hook = await fetch(`${h.base}/api/payments/webhook`, { method: 'POST', headers: { 'Content-Type': 'application/json', 'x-razorpay-event-id': uniq('evt_'), 'x-razorpay-signature': sign(config.payments.webhookSecret, Buffer.from(evt)) }, body: evt });
    assert.equal(hook.status, 200);
    const col = (await db().doc(`agent_collections/${c2.collectionId}`).get()).data();
    assert.equal(col.status, 'completed');
    const online = (await db().doc(`loan_payments/${col.onlinePaymentId}`).get()).data();
    assert.deepEqual([online.channel, online.agentId], ['online', ag.uid], 'online money is credited to the agent who collected it');
    s = await schedule(loanId);
    assert.equal(s[1].status, 'paid', 'instalment 2: cash + online cover what was left after the carry');
    assert.equal((await db().doc(`agents/${ag.uid}`).get()).data().cashInHandPaise, 200_000, 'only cash adds to cash in hand');

    // 3. online only, no carry: the order is opened, nothing recorded until it is paid
    const c3 = expect(await collect({ onlinePaise: 50_000 }), 201);
    assert.deepEqual([c3.status, c3.cash, c3.online.amountPaise], ['awaiting_online', null, 50_000]);

    const ov = expect(await api('GET', `/api/admin/agents/${ag.uid}`, { token: sup.token }), 200);
    assert.deepEqual(ov.today, { collections: 3, totalPaise: 400_000, cashPaise: 200_000, onlinePaise: 200_000 });
    assert.equal(ov.activeAssignments, 1);
    const cols = expect(await api('GET', `/api/admin/agents/${ag.uid}/collections`, { token: sup.token }), 200);
    assert.equal(cols.totals.totalPaise, 400_000);
    assert.ok(cols.collections.some((x) => x.carriedForward?.fromN === 1));
    const cust = expect(await api('GET', `/api/admin/agents/${ag.uid}/customers`, { token: sup.token }), 200).customers;
    assert.deepEqual(cust.map((x) => [x.loanId, x.name]), [[loanId, 'Priya Sharma']]);
    assert.match(cust[0].phoneMasked, /^XXXXXX\d{4}$/);
    const list = expect(await api('GET', '/api/admin/agents', { token: sup.token }), 200).agents.find((x) => x.agentId === ag.uid);
    assert.equal(list.activeAssignments, 1);
    expect(await api('GET', '/api/admin/agents/no-such-agent-9', { token: sup.token }), 404, 'NOT_FOUND');
    expect(await api('GET', `/api/admin/agents/${ag.uid}/collections?from=yesterday`, { token: sup.token }), 400, 'VALIDATION_ERROR');

    const handovers = expect(await api('GET', '/api/admin/handovers?status=submitted', { token: sup.token }), 200);
    assert.ok(Array.isArray(handovers.handovers));
  });

  await t.test('carry forward: never past the last instalment; the customer sees it on the schedule', async () => {
    const ag = await newAgent();
    const { loanId, c } = await activeLoan();
    expect(await assign(loanId, { agentId: ag.uid }), 200);
    // pay instalments 1–5 in full through the office, leaving only the last one
    expect(await api('POST', `/api/admin/loans/${loanId}/payments`, { token: A.token, body: { amountPaise: 4 * 216_667 + 216_666, channel: 'bank_transfer', reference: uniq('REF').toUpperCase().padEnd(12, 'X') } }), 201);
    expect(await api('POST', '/api/agent/collections', { token: ag.token, headers: idem(), body: { loanId, cashPaise: 1000, carryForward: true } }), 422, 'NO_NEXT_INSTALMENT');
    // closing the loan ends the assignment
    expect(await api('POST', '/api/agent/collections', { token: ag.token, headers: idem(), body: { loanId, cashPaise: 216_666 } }), 201);
    const loan = (await db().doc(`loans/${loanId}`).get()).data();
    assert.equal(loan.status, 'CLOSED');
    assert.equal((await db().doc(`agent_assignments/${loan.assignmentId}`).get()).data().status, 'ended');
    assert.deepEqual(expect(await api('GET', '/api/agent/portfolio', { token: ag.token }), 200).loans, []);
    const sched = expect(await api('GET', `/api/loans/${loanId}/schedule`, { token: c.token }), 200);
    assert.ok(sched.installments.every((i) => i.status === 'paid'));
  });
});
