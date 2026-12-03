const test = require('node:test');
const assert = require('node:assert');
const { corsOriginAllowed } = require('../src/lib/cors');
const app = require('../src/app');

test('origin rule: dev allows any localhost port, production only the allow-list', () => {
  const dev = { isProd: false, allowList: [] };
  const prod = { isProd: true, allowList: ['https://app.speedmoney.in'] };

  for (const o of ['http://localhost:54321', 'http://127.0.0.1:8080', 'http://localhost']) assert.equal(corsOriginAllowed(o, dev), true, o);
  for (const o of ['https://evil.example', 'http://localhost.evil.example', 'http://evil.example:3000']) assert.equal(corsOriginAllowed(o, dev), false, o);

  assert.equal(corsOriginAllowed('http://localhost:54321', prod), false); // dev rule never applies in production
  assert.equal(corsOriginAllowed('https://app.speedmoney.in', prod), true);
  assert.equal(corsOriginAllowed('https://other.example', prod), false);
  assert.equal(corsOriginAllowed(undefined, prod), true); // native app / curl: no Origin header
});

test('preflight from a Flutter web (Chrome) origin is accepted with the headers the app sends', async (t) => {
  const server = app.listen(0);
  t.after(() => server.close());
  const url = `http://127.0.0.1:${server.address().port}/api/onboarding/profile`;

  const pre = await fetch(url, {
    method: 'OPTIONS',
    headers: {
      Origin: 'http://localhost:51234',
      'Access-Control-Request-Method': 'POST',
      'Access-Control-Request-Headers': 'authorization,content-type,idempotency-key',
    },
  });
  assert.equal(pre.status, 204);
  assert.equal(pre.headers.get('access-control-allow-origin'), 'http://localhost:51234');
  const allowed = pre.headers.get('access-control-allow-headers').toLowerCase();
  for (const h of ['authorization', 'content-type', 'idempotency-key']) assert.ok(allowed.includes(h), h);

  const real = await fetch(`http://127.0.0.1:${server.address().port}/health`, { headers: { Origin: 'http://localhost:51234' } });
  assert.equal(real.headers.get('access-control-allow-origin'), 'http://localhost:51234');

  const evil = await fetch(`http://127.0.0.1:${server.address().port}/health`, { headers: { Origin: 'https://evil.example' } });
  assert.equal(evil.headers.get('access-control-allow-origin'), null);
});
