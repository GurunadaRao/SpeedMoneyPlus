// Probes, metrics and version headers (K2/K5/K13). npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup } = require('../helpers/emu');

test('health, metrics and version', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const h = await setup(t);
  const { api, expect, db } = h;
  await db().doc('app_config/main').get(); // the first Firestore call in a fresh process is slow (credential lookup); probes run warm

  await t.test('liveness and readiness', async () => {
    assert.equal(expect(await api('GET', '/health/live'), 200).status, 'live');
    assert.equal(expect(await api('GET', '/health/ready'), 200).status, 'ready');
  });

  await t.test('version endpoint and header', async () => {
    const v = expect(await api('GET', '/api/version'), 200);
    assert.equal(v.api, 1);
    assert.match(v.version, /^\d+\.\d+\.\d+$/);
  });

  await t.test('metrics are closed without a token, and bearer-protected with one', async () => {
    const prev = process.env.METRICS_TOKEN;
    delete process.env.METRICS_TOKEN;
    assert.equal((await api('GET', '/metrics')).status, 404);
    process.env.METRICS_TOKEN = 'metrics-secret-for-tests';
    assert.equal((await api('GET', '/metrics')).status, 404, 'no bearer');
    assert.equal((await api('GET', '/metrics', { headers: { authorization: 'Bearer wrong' } })).status, 404);
    const ok = await api('GET', '/metrics', { headers: { authorization: 'Bearer metrics-secret-for-tests' } });
    assert.equal(ok.status, 200);
    const text = typeof ok.body === 'string' ? ok.body : ok.text ?? '';
    assert.match(text, /http_requests_total\{method="GET",route="\/health\/live",status="200"\}/);
    assert.ok(!/ln_[a-f0-9]{24}|SML[0-9A-Z]{9}/.test(text), 'no ids in labels');
    if (prev === undefined) delete process.env.METRICS_TOKEN; else process.env.METRICS_TOKEN = prev;
  });
});
