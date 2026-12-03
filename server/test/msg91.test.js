// MSG91 transport rules: a send survives a connection blip (one retry), a timeout is never retried (the SMS may
// already be on its way), and verify is never retried (a second verify of a good code would fail).
process.env.NODE_ENV = 'test';
const test = require('node:test');
const assert = require('node:assert');
const config = require('../src/config');
const { msg91Provider } = require('../src/lib/msg91');

Object.assign(config.msg91, { widgetId: 'w', tokenAuth: 't' });
const realFetch = global.fetch;
test.afterEach(() => { global.fetch = realFetch; });

const ok = (o, status = 200) => ({ ok: status < 400, status, json: async () => o });
const flaky = (...steps) => {
  const calls = [];
  global.fetch = async (url) => {
    calls.push(String(url).split('/').pop());
    const s = steps[Math.min(calls.length - 1, steps.length - 1)];
    if (s instanceof Error) throw s;
    return s;
  };
  return calls;
};

test('send retries once after a connection failure', async () => {
  const calls = flaky(new TypeError('fetch failed'), ok({ type: 'success', message: 'req1' }));
  assert.deepEqual(await msg91Provider.send('919876543210'), { reqId: 'req1' });
  assert.equal(calls.length, 2);
});

test('send retries once after a 5xx, then gives up', async () => {
  const calls = flaky(ok({}, 503));
  await assert.rejects(msg91Provider.send('919876543210'), { code: 'OTP_SEND_FAILED' });
  assert.equal(calls.length, 2);
});

test('send never retries a timeout', async () => {
  const timeout = Object.assign(new Error('timed out'), { name: 'TimeoutError' });
  const calls = flaky(timeout);
  await assert.rejects(msg91Provider.send('919876543210'), { code: 'OTP_PROVIDER_UNAVAILABLE' });
  assert.equal(calls.length, 1);
});

test('verify is never retried', async () => {
  const calls = flaky(new TypeError('fetch failed'), ok({ type: 'success' }));
  await assert.rejects(msg91Provider.verify('req1', '123456'), { code: 'OTP_PROVIDER_UNAVAILABLE' });
  assert.equal(calls.length, 1);
});
