// "No route without protection": a static check of every loan route file (no emulator needed).
// Customer and agent routers must authenticate before their first route; every admin route must name its permission;
// permissions used by routes must exist; and the only public loan-related endpoint is the signature-checked webhook.
process.env.NODE_ENV = 'test';
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');
const { ALL } = require('../src/security/permissions');

const dir = path.join(__dirname, '../src/loans');
const read = (f) => fs.readFileSync(path.join(dir, f), 'utf8');
const routeLines = (src) => src.split('\n').filter((l) => /^router\.(get|post|put|patch|delete)\(/.test(l));
const firstIndex = (src, re) => { const m = re.exec(src); return m ? m.index : -1; };

test('customer routes authenticate before any route is declared', () => {
  for (const file of ['customer.routes.js', 'referral.routes.js', '../compliance/me.routes.js']) {
    const src = read(file);
    const auth = firstIndex(src, /router\.use\([^)]*verifyCustomerAuth/);
    const firstRoute = firstIndex(src, /\nrouter\.(get|post|put|patch|delete)\(/);
    assert.ok(auth > -1 && firstRoute > -1 && auth < firstRoute, `${file}: verifyCustomerAuth must come first`);
    assert.ok(routeLines(src).length >= 3, `${file} has routes`);
  }
});

test('agent routes authenticate and require agent.collect before any route', () => {
  const src = read('agent.routes.js');
  const use = firstIndex(src, /router\.use\([^)]*verifyAgentAuth[^)]*requirePermission\('agent\.collect'\)/);
  assert.ok(use > -1 && use < firstIndex(src, /\nrouter\.(get|post)\(/));
});

test('every admin route declares a permission, and every permission it names exists', () => {
  const lines = [...routeLines(read('admin.routes.js')), ...routeLines(read('../admin/ops.routes.js'))];
  assert.ok(lines.length >= 20, `found ${lines.length} admin routes`); // guards against the scan silently matching nothing
  const used = new Set();
  for (const line of lines) {
    const m = /need\(([^)]*)\)/.exec(line);
    assert.ok(m, `admin route without a permission: ${line.trim().slice(0, 90)}`);
    for (const p of m[1].split(',').map((s) => s.trim().replace(/['"]/g, ''))) { assert.ok(ALL.includes(p), `unknown permission ${p}`); used.add(p); }
  }
  assert.ok(used.has('loans.disburse') && used.has('pii.read') && used.has('payments.reverse') && used.has('charges.write'));
});

test('the loan admin router is mounted behind the admin authentication', () => {
  const src = fs.readFileSync(path.join(__dirname, '../src/admin/admin.routes.js'), 'utf8');
  const auth = firstIndex(src, /router\.use\(verifyAdminAuth/);
  assert.ok(auth > -1);
  assert.ok(auth < firstIndex(src, /router\.use\(require\('\.\.\/loans\/admin\.routes'\)\)/));
});

test('the app mounts the payment webhook before the JSON parser and nothing else is unauthenticated', () => {
  const app = fs.readFileSync(path.join(__dirname, '../src/app.js'), 'utf8');
  assert.ok(app.indexOf("'/api/payments/webhook'") > -1 && app.indexOf("'/api/payments/webhook'") < app.indexOf('express.json('));
  assert.match(app, /Cache-Control', 'no-store'/);
  assert.equal(routeLines(read('payments.webhook.js')).length, 1, 'the webhook has a single POST route (its HMAC signature is the authentication)');
});

test('customer and agent handlers scope by the token uid, never by an id from the request body', () => {
  for (const file of ['customer.routes.js', 'referral.routes.js', 'agent.routes.js']) {
    for (const line of routeLines(read(file))) {
      assert.ok(!/req\.body\.(uid|userId|customerId|agentId)/.test(line), `${file}: owner taken from the body: ${line.trim().slice(0, 80)}`);
      assert.ok(/req\.user\.uid/.test(line) || /products\.customerList|application\.quote/.test(line), `${file}: handler does not scope by the token uid: ${line.trim().slice(0, 80)}`);
    }
  }
});
