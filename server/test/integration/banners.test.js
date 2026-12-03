// Home banners end to end (npm run test:emu): admin creates + uploads a picture + publishes, the public carousel and
// picture URL serve it, and every guard holds (picture required to go live, real image bytes only, size cap, roles).
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup } = require('../helpers/emu');

const PNG = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(64, 1)]);

test('home banners: admin upload → customer carousel', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const { api, expect, admin, base } = await setup(t);
  const { token } = await admin('admin');
  const support = (await admin('support')).token;
  const raw = (path, buf, tk = token, type = 'image/png') => fetch(base + path, { method: 'PUT', headers: { Authorization: `Bearer ${tk}`, 'Content-Type': type }, body: buf })
    .then(async (r) => ({ status: r.status, body: await r.json().catch(() => ({})) }));

  // create: starts hidden, no picture
  const b = expect(await api('POST', '/api/admin/banners', { token, body: { title: 'Festive offer', subtitle: 'Low rates this week', badgeText: 'NEW', ctaLabel: 'Apply now', ctaRoute: 'products', order: 1 } }), 201);
  assert.equal(b.badgeText, 'NEW');
  assert.match(b.bannerId, /^bnr_[a-f0-9]{24}$/);
  assert.equal(b.active, false);
  assert.equal(b.imageUrl, null);
  expect(await api('POST', '/api/admin/banners', { token, body: { title: 'x', ctaLabel: 'Go' } }), 400, 'VALIDATION_ERROR'); // label without destination
  expect(await api('POST', '/api/admin/banners', { token: support, body: { title: 'x' } }), 403, 'FORBIDDEN'); // read-only role

  // can't go live without a picture
  const live = { title: 'Festive offer', subtitle: 'Low rates this week', ctaLabel: 'Apply now', ctaRoute: 'products', order: 1, active: true };
  expect(await api('PUT', `/api/admin/banners/${b.bannerId}`, { token, body: live }), 409, 'BANNER_IMAGE_REQUIRED');

  // picture: real image bytes only, size capped
  assert.equal((await raw(`/api/admin/banners/${b.bannerId}/image`, Buffer.from('<svg onload=alert(1)>'))).body.error.code, 'UNSUPPORTED_FILE_TYPE');
  assert.equal((await raw(`/api/admin/banners/${b.bannerId}/image`, Buffer.concat([PNG, Buffer.alloc(710 * 1024)]))).status, 413);
  const up = await raw(`/api/admin/banners/${b.bannerId}/image`, PNG);
  assert.equal(up.status, 200, JSON.stringify(up.body));
  assert.equal(up.body.imageMime, 'image/png');
  assert.match(up.body.imageUrl, /\/image\?v=1$/);

  // not live yet → not in the carousel
  assert.equal((await (await fetch(`${base}/api/banners`)).json()).banners.some((x) => x.bannerId === b.bannerId), false);
  expect(await api('PUT', `/api/admin/banners/${b.bannerId}`, { token, body: live }), 200);
  const carousel = await (await fetch(`${base}/api/banners`)).json();
  const shown = carousel.banners.find((x) => x.bannerId === b.bannerId);
  assert.deepEqual(Object.keys(shown).sort(), ['badgeText', 'bannerId', 'ctaLabel', 'ctaRoute', 'imageUrl', 'subtitle', 'title']); // nothing internal leaks

  // the picture is public, cacheable and byte-identical
  const img = await fetch(base + shown.imageUrl);
  assert.equal(img.status, 200);
  assert.equal(img.headers.get('content-type'), 'image/png');
  assert.match(img.headers.get('cache-control'), /immutable/);
  assert.ok(Buffer.from(await img.arrayBuffer()).equals(PNG));

  // a window in the future hides it; deleting removes it and its picture
  expect(await api('PUT', `/api/admin/banners/${b.bannerId}`, { token, body: { ...live, startsAt: new Date(Date.now() + 864e5).toISOString() } }), 200);
  assert.equal((await (await fetch(`${base}/api/banners`)).json()).banners.some((x) => x.bannerId === b.bannerId), false);
  expect(await api('DELETE', `/api/admin/banners/${b.bannerId}`, { token }), 200);
  assert.equal((await fetch(base + shown.imageUrl)).status, 404);
  expect(await api('GET', '/api/admin/banners/nope', { token }), 404);
});
