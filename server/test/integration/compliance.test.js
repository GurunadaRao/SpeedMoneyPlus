// Phase 4 M15–M18: grievances, consent, data requests, preferences. Run via: npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, uniq, idem } = require('../helpers/emu');
const L = require('../helpers/loans');

test('compliance: grievances, consent, data requests, preferences', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, admin, customer, db, config } = h;
  Object.assign(config, { devOtpBypass: true });
  Object.assign(config.policy, { otpResendCooldownSec: 0, otpMaxPerHour: 100000 });
  const sa = await admin('super_admin');
  const A = await admin('admin', `cmp-a-${uniq('x')}@loan-test.in`);
  const uw = await admin('underwriter');
  const sup = await admin('support');
  const me = (path, who, method = 'GET', body, headers) => api(method, `/api/me${path}`, { token: who.token, body, headers });
  const adm = (path, who = sup, method = 'GET', body) => api(method, `/api/admin${path}`, { token: who.token, body });
  const GRV = { category: 'payment', subject: 'Charged twice for one instalment', description: 'I paid my instalment on the 5th and it shows two debits.' };

  await t.test('grievance: file (idempotent), converse, internal notes stay internal, resolve, rate', async () => {
    const c = await customer(uniq('gr'));
    const other = await customer(uniq('gr'));
    expect(await api('POST', '/api/me/grievances', { body: GRV }), 401);
    for (const bad of [{}, { ...GRV, category: 'weather' }, { ...GRV, subject: 'x' }, { ...GRV, description: 'short' }, { ...GRV, extra: 1 }, { ...GRV, loanId: 'ln_nope' }]) {
      assert.equal((await me('/grievances', c, 'POST', bad)).status, 400, JSON.stringify(bad));
    }
    expect(await me('/grievances', c, 'POST', { ...GRV, loanId: `ln_${'0'.repeat(24)}` }), 404, 'NOT_FOUND');
    const key = idem();
    const g = expect(await me('/grievances', c, 'POST', GRV, key), 201);
    assert.deepEqual([g.status, g.category], ['open', 'payment']);
    assert.ok(new Date(g.slaDueAt) > new Date(Date.now() + 13 * 864e5), 'a 14 day deadline is set');
    const again = expect(await me('/grievances', c, 'POST', GRV, key), 201);
    assert.equal(again.grvId, g.grvId, 'a retry with the same key returns the same grievance');
    assert.equal(expect(await me('/grievances', c), 200).grievances.length, 1);
    expect(await me(`/grievances/${g.grvId}`, other), 404, 'NOT_FOUND');
    expect(await me('/grievances/nope', c), 404, 'NOT_FOUND');
    assert.ok((await db().collection('admin_inbox').where('type', '==', 'grievance_filed').get()).size >= 1);

    expect(await adm('/grievances', uw), 403, 'FORBIDDEN');
    const q = expect(await adm('/grievances?status=open'), 200).grievances;
    assert.ok(q.some((x) => x.grvId === g.grvId && x.uid === c.uid));
    expect(await adm(`/grievances/${g.grvId}/assign`, sup, 'POST', { assignee: A.adminId }), 200);
    expect(await adm(`/grievances/${g.grvId}/messages`, sup, 'POST', { text: 'Looking at your bank debit now.', internal: false }), 201);
    expect(await adm(`/grievances/${g.grvId}/messages`, sup, 'POST', { text: 'Suspect a gateway duplicate, check Razorpay.', internal: true }), 201);
    expect(await me(`/grievances/${g.grvId}/messages`, c, 'POST', { text: 'Thank you, I can send the screenshot.' }), 201);
    const own = expect(await me(`/grievances/${g.grvId}`, c), 200);
    assert.equal(own.grievance.status, 'in_progress');
    assert.deepEqual(own.messages.map((m) => m.by), ['staff', 'customer'], 'the internal note is not shown to the customer');
    assert.ok(!JSON.stringify(own).includes('Razorpay'));
    assert.equal(expect(await adm(`/grievances/${g.grvId}`), 200).messages.length, 3, 'staff see the internal note too');
    assert.ok((await db().collection(`users/${c.uid}/notifications`).where('type', '==', 'grievance_update').get()).size >= 1);

    expect(await me(`/grievances/${g.grvId}/rating`, c, 'POST', { rating: 5 }), 409, 'NOT_RESOLVED');
    assert.equal((await adm(`/grievances/${g.grvId}/resolve`, sup, 'POST', { resolution: 'short' })).status, 400);
    expect(await adm(`/grievances/${g.grvId}/resolve`, sup, 'POST', { resolution: 'The duplicate debit was refunded to your account.' }), 200);
    expect(await adm(`/grievances/${g.grvId}/resolve`, sup, 'POST', { resolution: 'The duplicate debit was refunded to your account.' }), 409, 'ALREADY_RESOLVED');
    assert.equal((await me(`/grievances/${g.grvId}/rating`, c, 'POST', { rating: 9 })).status, 400);
    expect(await me(`/grievances/${g.grvId}/rating`, c, 'POST', { rating: 5 }), 200);
    expect(await adm(`/grievances/${g.grvId}/close`, sup, 'POST', {}), 200);
    expect(await me(`/grievances/${g.grvId}/messages`, c, 'POST', { text: 'one more thing' }), 409, 'GRIEVANCE_CLOSED');
  });

  await t.test('grievance: a reply within a week reopens it; a limit on open ones; the SLA job escalates once', async () => {
    const c = await customer(uniq('gr'));
    const first = expect(await me('/grievances', c, 'POST', GRV), 201);
    expect(await adm(`/grievances/${first.grvId}/resolve`, sup, 'POST', { resolution: 'Resolved by refunding the amount.' }), 200);
    expect(await me(`/grievances/${first.grvId}/messages`, c, 'POST', { text: 'The refund has not arrived.' }), 201);
    assert.equal(expect(await me(`/grievances/${first.grvId}`, c), 200).grievance.status, 'in_progress');
    const old = await customer(uniq('gr'));
    for (let i = 0; i < config.policy.maxOpenGrievances; i += 1) expect(await me('/grievances', old, 'POST', GRV), 201);
    expect(await me('/grievances', old, 'POST', GRV), 409, 'TOO_MANY_OPEN_GRIEVANCES');

    const jobs = require('../../src/jobs');
    const n0 = await jobs.grievanceSlaScan();
    await db().doc(`grievances/${first.grvId}`).update({ slaDueAt: new Date(Date.now() - 3600e3) });
    assert.ok((await jobs.grievanceSlaScan()) >= 1);
    assert.equal((await db().doc(`grievances/${first.grvId}`).get()).data().status, 'escalated');
    assert.equal(await jobs.grievanceSlaScan(), n0, 'an escalated grievance is not escalated again');
    assert.ok((await db().collection('admin_inbox').where('type', '==', 'grievance_sla_breached').get()).size >= 1);
  });

  await t.test('consent: catalogue, grant and withdraw are recorded with history', async () => {
    const c = await customer(uniq('cs'));
    const list = expect(await me('/consents', c), 200).consents;
    assert.deepEqual(list.map((x) => x.purpose).sort(), ['analytics', 'credit_bureau', 'marketing_comms', 'partner_sharing']);
    assert.ok(list.every((x) => x.granted === false && x.version === 1 && x.description), 'nothing is pre-ticked');
    expect(await me('/consents/telepathy', c, 'PUT', { granted: true }), 404, 'NOT_FOUND');
    assert.equal((await me('/consents/analytics', c, 'PUT', { granted: 'yes' })).status, 400);
    expect(await me('/consents/credit_bureau', c, 'PUT', { granted: true }), 200);
    const svc = require('../../src/compliance/compliance.service');
    assert.equal(await svc.isGranted(c.uid, 'credit_bureau'), true);
    expect(await me('/consents/credit_bureau', c, 'PUT', { granted: false }), 200);
    assert.equal(await svc.isGranted(c.uid, 'credit_bureau'), false);
    const events = await db().collection(`consents/${c.uid}/events`).orderBy('at').get();
    assert.deepEqual(events.docs.map((d) => d.data().granted), [true, false], 'every change is kept');
    assert.equal(expect(await me('/consents', c), 200).consents.find((x) => x.purpose === 'credit_bureau').granted, false);
  });

  await t.test('preferences: defaults, partial updates, language, quiet hours; offers need consent and record it', async () => {
    const c = await customer(uniq('pf'));
    const d = expect(await me('/preferences', c), 200);
    assert.deepEqual([d.language, d.channels.push, d.categories.offers, d.quietHours.enabled], ['en', true, false, false]);
    for (const bad of [{ language: 'klingon' }, { channels: { pigeon: true } }, { quietHours: { start: '25:00' } }, { categories: { offers: 'yes' } }, { extra: 1 }]) {
      assert.equal((await me('/preferences', c, 'PUT', bad)).status, 400, JSON.stringify(bad));
    }
    const u = expect(await me('/preferences', c, 'PUT', { language: 'hi', channels: { whatsapp: true }, quietHours: { enabled: true, start: '22:00', end: '07:00' } }), 200);
    assert.deepEqual([u.language, u.channels.whatsapp, u.channels.push, u.quietHours.start], ['hi', true, true, '22:00']);
    const o = expect(await me('/preferences', c, 'PUT', { categories: { offers: true } }), 200);
    assert.equal(o.categories.offers, true);
    assert.equal(await require('../../src/compliance/compliance.service').isGranted(c.uid, 'marketing_comms'), true, 'turning offers on records the consent');
    expect(await me('/preferences', c, 'PUT', { categories: { offers: false } }), 200);
    assert.equal(await require('../../src/compliance/compliance.service').isGranted(c.uid, 'marketing_comms'), false);
  });

  await t.test('data requests: access export, correction, erasure (guarded by the real erasure rules)', async () => {
    const product = await L.newProduct(h, A);
    const c = await customer(uniq('dr'));
    const exp = expect(await me('/data-export', c), 200);
    assert.deepEqual(Object.keys(exp).sort(), ['consents', 'exportedAt', 'grievances', 'loans', 'payments', 'preferences', 'profile']);
    assert.equal(exp.profile.firstName, 'Priya');
    assert.ok(!JSON.stringify([exp.loans, exp.payments]).match(/\b\d{12}\b/), 'no full identifiers in loans');
    assert.ok((await db().collection('data_requests').where('uid', '==', c.uid).where('type', '==', 'access').get()).size >= 1, 'the export is itself recorded');

    assert.equal((await me('/data-requests', c, 'POST', { type: 'selfie' })).status, 400);
    const r = expect(await me('/data-requests', c, 'POST', { type: 'correction', details: 'My surname is spelled wrongly.' }), 201);
    expect(await me('/data-requests', c, 'POST', { type: 'correction', details: 'My surname is spelled wrongly.' }), 409, 'REQUEST_ALREADY_PENDING');
    expect(await adm('/data-requests', uw), 403, 'FORBIDDEN');
    assert.ok(expect(await adm('/data-requests?status=pending', A), 200).requests.some((x) => x.dsrId === r.dsrId));
    expect(await adm(`/data-requests/${r.dsrId}/decide`, A, 'POST', { approve: true, note: 'Corrected through the profile edit flow.' }), 200);
    expect(await adm(`/data-requests/${r.dsrId}/decide`, A, 'POST', { approve: true, note: 'again please' }), 409, 'ALREADY_DECIDED');

    // erasure with an open loan is refused by the archive rules and the request stays pending
    const borrower = await customer(uniq('dr'));
    await L.applied(h, borrower, product.productId);
    const e1 = expect(await me('/data-requests', borrower, 'POST', { type: 'erasure', details: 'Please delete everything about me.' }), 201);
    const blocked = await adm(`/data-requests/${e1.dsrId}/decide`, A, 'POST', { approve: true, note: 'Approved after review.' });
    assert.ok(blocked.status >= 400, blocked.text);
    assert.equal((await db().doc(`data_requests/${e1.dsrId}`).get()).data().status, 'pending');
    expect(await adm(`/data-requests/${e1.dsrId}/decide`, A, 'POST', { approve: false, note: 'Open loan, cannot erase yet.' }), 200);
    // a customer with nothing open is archived on approval: sign-in removed, the record kept
    const e2 = expect(await me('/data-requests', c, 'POST', { type: 'erasure', details: 'Please delete everything about me.' }), 201);
    expect(await adm(`/data-requests/${e2.dsrId}/decide`, A, 'POST', { approve: true, note: 'Approved after review.' }), 200);
    const archived = (await db().doc(`users/${c.uid}`).get()).data();
    assert.deepEqual([archived.accountStatus, archived.firstName], ['archived', 'Priya']);
  });

  await t.test('grievance officer: published to the apps, super admin only', async () => {
    const officer = { name: 'Asha Verma', email: 'grievance@speedmoneyplus.in', phone: '9876543210', address: '12 MG Road, Bengaluru 560001', hours: 'Mon-Sat 10:00-18:00', reason: 'regulatory requirement' };
    expect(await api('PUT', '/api/admin/config/grievance-officer', { token: A.token, body: officer }), 403, 'FORBIDDEN');
    assert.equal((await api('PUT', '/api/admin/config/grievance-officer', { token: sa.token, body: { ...officer, phone: '12' } })).status, 400);
    expect(await api('PUT', '/api/admin/config/grievance-officer', { token: sa.token, body: officer }), 200);
    require('../../src/ops/ops.service').resetCache();
    const pub = await (await fetch(`${h.base}/api/config`)).json();
    assert.deepEqual([pub.grievanceOfficer.name, pub.grievanceOfficer.phone], ['Asha Verma', '9876543210']);
  });
});
