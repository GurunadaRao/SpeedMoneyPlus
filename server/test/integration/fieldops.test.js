// Agent field operations (G4–G10): visits, promises, follow-ups, history, targets, performance, conduct. npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq, idem } = require('../helpers/emu');
const L = require('../helpers/loans');
const { settlePromises } = require('../../src/loans/fieldops.service');
const { istDate } = require('../../src/loans/common');

const PW = 'Field-Agent-Pass-9';
const phone = () => `98${String(Math.floor(Math.random() * 1e8)).padStart(8, '0')}`;
const plus = (n) => istDate(new Date(Date.now() + n * 86400e3));

test('field ops: visits, promises, follow-ups, targets, performance, conduct', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, db, config, signIn } = h;
  Object.assign(config, { devOtpBypass: true });
  Object.assign(config.policy, { otpResendCooldownSec: 0, otpMaxPerHour: 100000 });
  const A = await admin('admin', `fo-a-${uniq('x')}@loan-test.in`);
  const B = await admin('admin', `fo-b-${uniq('x')}@loan-test.in`);
  const sup = await admin('support');
  const product = await L.newProduct(h, A);

  const newAgent = async () => {
    const email = `${uniq('fo')}@agents.test`;
    const out = expect(await api('POST', '/api/admin/agents', { token: A.token, body: { email, name: 'Suresh Kumar', phone: phone(), password: PW } }), 201);
    const login = expect(await api('POST', '/api/agent/auth/login', { body: { email, password: PW } }), 200);
    return { uid: out.agentId, token: await signIn(login.customToken) };
  };
  const loanFor = async (agent) => {
    const c = await customer(uniq('fo'));
    const loanId = await L.activeLoan(h, { starter: A, confirmer: B, verifier: A }, c, product.productId);
    expect(await api('POST', `/api/admin/loans/${loanId}/assign-agent`, { token: A.token, body: { agentId: agent.uid } }), 200);
    return loanId;
  };
  const visit = (agent, body, key = uniq('visit-key')) => api('POST', '/api/agent/visits', { token: agent.token, headers: { 'Idempotency-Key': key }, body });

  const ag = await newAgent();
  const other = await newAgent();
  const loanId = await loanFor(ag);

  await t.test('a visit is logged once per key; only own active loans; promises validated', async () => {
    const key = uniq('vk');
    const body = { loanId, outcome: 'not_home', note: 'Door locked', geo: { lat: 18.5, lng: 73.8 }, followUpOn: plus(1) };
    const v = expect(await visit(ag, body, key), 201);
    assert.match(v.visitId, /^vis_[a-f0-9]{24}$/);
    assert.equal(expect(await visit(ag, body, key), 201).visitId, v.visitId, 'retry');
    expect(await visit(ag, { loanId, outcome: 'other' }, key), 422, 'IDEMPOTENCY_KEY_REUSED');
    assert.equal((await db().collection('agent_visits').where('loanId', '==', loanId).get()).size, 1);
    expect(await visit(other, { loanId, outcome: 'other' }), 404, 'NOT_FOUND');
    expect(await api('POST', '/api/agent/visits', { token: ag.token, body: { loanId, outcome: 'other' } }), 400, 'IDEMPOTENCY_KEY_REQUIRED');
    expect(await visit(ag, { loanId, outcome: 'bogus' }), 400, 'VALIDATION_ERROR');
    expect(await visit(ag, { loanId, outcome: 'met_promised' }), 400, 'VALIDATION_ERROR');
    expect(await visit(ag, { loanId, outcome: 'other', promiseAmountPaise: 500, promiseDate: plus(1) }), 400, 'VALIDATION_ERROR');
    expect(await visit(ag, { loanId, outcome: 'met_promised', promiseAmountPaise: 50000, promiseDate: plus(-1) }), 422, 'INVALID_PROMISE_DATE');
    expect(await visit(ag, { loanId, outcome: 'met_promised', promiseAmountPaise: 50000, promiseDate: plus(90) }), 422, 'INVALID_PROMISE_DATE');
  });

  await t.test('promise + follow-up: listed when due, cleared by a later visit, kept or broken settled by the job', async () => {
    const promised = expect(await visit(ag, { loanId, outcome: 'met_promised', promiseAmountPaise: 100000, promiseDate: plus(2) }), 201);
    assert.ok(promised.promiseId);
    const none = expect(await api('GET', `/api/agent/follow-ups?date=${plus(0)}`, { token: ag.token }), 200);
    assert.equal(none.promises.length, 0, 'not due yet');
    const due = expect(await api('GET', `/api/agent/follow-ups?date=${plus(2)}`, { token: ag.token }), 200);
    assert.deepEqual(due.promises.map((p) => p.promiseId), [promised.promiseId]);
    assert.ok(due.followUps.some((f) => f.visitId === promised.visitId));
    expect(await visit(ag, { loanId, outcome: 'met_refused', note: 'Will not pay' }), 201);
    assert.equal(expect(await api('GET', `/api/agent/follow-ups?date=${plus(2)}`, { token: ag.token }), 200).followUps.length, 0);

    await db().doc(`promises/${promised.promiseId}`).update({ promiseDate: plus(-1) });
    assert.equal(await settlePromises(), 1);
    assert.equal((await db().doc(`promises/${promised.promiseId}`).get()).data().status, 'broken');
    assert.equal(await settlePromises(), 0, 'settled promises are not revisited');

    const ag2 = await newAgent();
    const loan2 = await loanFor(ag2);
    const p2 = expect(await visit(ag2, { loanId: loan2, outcome: 'met_promised', promiseAmountPaise: 100000, promiseDate: plus(1) }), 201);
    expect(await api('POST', '/api/agent/payments/cash', { token: ag2.token, headers: idem(), body: { loanId: loan2, amountPaise: 100000 } }), 201);
    await db().doc(`promises/${p2.promiseId}`).update({ promiseDate: plus(-1) });
    await settlePromises();
    assert.equal((await db().doc(`promises/${p2.promiseId}`).get()).data().status, 'kept');
  });

  await t.test('contact history: own loans for the agent; staff see any loan; another agent gets 404', async () => {
    const mine = expect(await api('GET', `/api/agent/loans/${loanId}/history`, { token: ag.token }), 200);
    assert.ok(mine.visits.length >= 3 && mine.promises.length >= 1);
    expect(await api('GET', `/api/agent/loans/${loanId}/history`, { token: other.token }), 404, 'NOT_FOUND');
    const staff = expect(await api('GET', `/api/admin/loans/${loanId}/contact-history`, { token: sup.token }), 200);
    assert.equal(staff.visits.length, mine.visits.length);
    assert.ok(!JSON.stringify(mine).includes('requestHash'));
  });

  await t.test('targets and performance', async () => {
    const month = istDate().slice(0, 7);
    const put = (who, id, body) => api('PUT', `/api/admin/agents/${id}/targets`, { token: who.token, body });
    expect(await put(sup, ag.uid, { month, collectionPaise: 1, visits: 1 }), 403, 'FORBIDDEN');
    expect(await put(A, ag.uid, { month: '2026-13', collectionPaise: 1, visits: 1 }), 400, 'VALIDATION_ERROR');
    expect(await put(A, `agt_${'0'.repeat(24)}`, { month, collectionPaise: 1, visits: 1 }), 404, 'NOT_FOUND');
    expect(await put(A, ag.uid, { month, collectionPaise: 400000, visits: 10 }), 200);
    const perf = expect(await api('GET', '/api/agent/performance', { token: ag.token }), 200);
    assert.equal(perf.month, month);
    assert.equal(perf.visits, 3);
    assert.deepEqual(perf.promises, { made: 1, kept: 0, broken: 1, open: 0 });
    assert.equal(perf.promiseKeptPct, 0);
    assert.deepEqual([perf.target.collectionPaise, perf.target.visitsPct], [400000, 30]);
    assert.equal(expect(await api('GET', `/api/admin/agents/${ag.uid}/performance?month=${month}`, { token: sup.token }), 200).visits, 3);
    expect(await api('GET', '/api/agent/performance?month=bad', { token: ag.token }), 400, 'VALIDATION_ERROR');
  });

  await t.test('conduct guidelines: acknowledge the current version only', async () => {
    const c0 = expect(await api('GET', '/api/agent/conduct', { token: other.token }), 200);
    assert.equal(c0.acknowledged, false);
    expect(await api('POST', '/api/agent/conduct/ack', { token: other.token, body: { version: 'old' } }), 409, 'CONDUCT_VERSION_MISMATCH');
    const c1 = expect(await api('POST', '/api/agent/conduct/ack', { token: other.token, body: { version: c0.version } }), 200);
    assert.equal(c1.acknowledged, true);
    const prev = config.policy.conductVersion;
    config.policy.conductVersion = '2099-01';
    assert.equal(expect(await api('GET', '/api/agent/conduct', { token: other.token }), 200).acknowledged, false, 'a new version needs a fresh ack');
    config.policy.conductVersion = prev;
  });
});
