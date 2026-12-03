// Phase 3: loan products + admin-configurable charges. Run via: npm run test:emu
const test = require('node:test');
const assert = require('node:assert');
const { EMU, setup, idem, productBody } = require('../helpers/emu');

test('loan products & charges', { skip: !EMU && 'run via npm run test:emu' }, async (t) => {
  const { api, expect, admin, customer, db } = await setup(t);
  const adm = await admin('admin');
  const uw = await admin('underwriter');
  const sup = await admin('support');
  const cust = await customer('cust_products');

  await t.test('charges: defaults are seeded (platform ₹500, service ₹50) and readable by staff only', async () => {
    const { charges } = expect(await api('GET', '/api/admin/loan-charges', { token: sup.token }), 200);
    const by = Object.fromEntries(charges.map((c) => [c.code, c]));
    assert.deepEqual([by.platform_charge.type, by.platform_charge.value, by.platform_charge.active], ['fixed', 50000, true]);
    assert.deepEqual([by.service_charge.type, by.service_charge.value], ['fixed', 5000]);
    expect(await api('GET', '/api/admin/loan-charges'), 401);
    expect(await api('GET', '/api/admin/loan-charges', { token: cust.token }), 403, 'FORBIDDEN');
  });

  await t.test('charges: only admin+ may change them, with optimistic versioning and sane limits', async () => {
    // A dedicated code, so this test never disturbs the real platform/service charges other tests quote against.
    const code = `test_charge_${Math.random().toString(36).slice(2, 8)}`;
    const put = (token, body, c = code) => api('PUT', `/api/admin/loan-charges/${c}`, { token, body });
    const body = (over = {}) => ({ label: 'Test charge', type: 'fixed', value: 60000, active: true, ...over });
    expect(await put(uw.token, body()), 403, 'FORBIDDEN');
    expect(await put(sup.token, body()), 403, 'FORBIDDEN');
    expect(await put(adm.token, body({ expectedVersion: 3 })), 409, 'VERSION_CONFLICT'); // a new charge starts without a version
    expect(await put(adm.token, body({ type: 'percent', value: 3001 })), 400, 'VALIDATION_ERROR');
    expect(await put(adm.token, body({ value: -1 })), 400, 'VALIDATION_ERROR');
    expect(await put(adm.token, { ...body(), extra: 1 }), 400, 'VALIDATION_ERROR');
    expect(await put(adm.token, body(), 'Bad-Code'), 400, 'INVALID_CHARGE_CODE');
    const created = expect(await put(adm.token, body()), 200);
    assert.deepEqual([created.version, created.value], [1, 60000]);
    expect(await put(adm.token, body({ value: 70000 })), 409, 'VERSION_CONFLICT'); // an existing charge needs its version
    expect(await put(adm.token, body({ expectedVersion: 9 })), 409, 'VERSION_CONFLICT');
    const updated = expect(await put(adm.token, body({ value: 70000, expectedVersion: 1 })), 200);
    assert.deepEqual([updated.version, updated.value], [2, 70000]);
    expect(await put(adm.token, body({ value: 70000, active: false, expectedVersion: 1 })), 409, 'VERSION_CONFLICT'); // stale
    const audits = (await db().collection('audit_events').where('type', '==', 'loan_charge_updated').get()).docs.filter((d) => d.data().meta.code === code);
    assert.equal(audits.length, 2, 'every change is audited');
  });

  let product;
  await t.test('products: create is validated, idempotent, and needs products.write', async () => {
    const H = idem();
    const post = (token, body, headers = idem()) => api('POST', '/api/admin/loan-products', { token, body, headers });
    expect(await post(uw.token, productBody()), 403, 'FORBIDDEN');
    expect(await post(adm.token, productBody(), {}), 400, 'IDEMPOTENCY_KEY_REQUIRED');
    for (const over of [
      { maxAmountPaise: 500_000 }, // max < min
      { amountStepPaise: 300_000 }, // min not a multiple of the step
      { tiers: [] }, { tiers: [{ tenureMonths: 6, flatRateBps: 3000 }, { tenureMonths: 6, flatRateBps: 3200 }] },
      { tiers: [{ tenureMonths: 0, flatRateBps: 3000 }] }, { tiers: [{ tenureMonths: 6, flatRateBps: 0 }] },
      { frequencies: [] }, { frequencies: ['monthly', 'monthly'] }, { frequencies: ['weekly'] },
      { status: 'archived' }, { title: 'x' }, { chargeCodes: ['platform_charge', 'platform_charge'] },
      { assetDocThresholdPaise: 99_999_999_999 }, { expectedVersion: 1 }, { surprise: true },
      { amountChipsPaise: [500_000] }, { amountChipsPaise: [25_000_000] }, // below min, above max
      { amountChipsPaise: [1_200_000] }, { amountChipsPaise: [1_500_000, 1_500_000] }, // off-step, duplicate
      { amountChipsPaise: Array.from({ length: 9 }, (_, i) => 1_000_000 + i * 500_000) }, // too many
    ]) {
      const r = await post(adm.token, productBody(over));
      assert.equal(r.status, 400, `${JSON.stringify(over)} → ${r.text}`);
    }
    expect(await post(adm.token, productBody({ chargeCodes: ['no_such_charge'] })), 422, 'UNKNOWN_CHARGE_CODE');

    const chips = { amountChipsPaise: [5_000_000, 1_000_000, 2_500_000] };
    const created = expect(await post(adm.token, productBody(chips), H), 201);
    assert.match(created.productId, /^lp_[a-f0-9]{24}$/);
    assert.deepEqual(created.tiers.map((x) => x.tenureMonths), [6, 12], 'tiers are stored sorted');
    assert.deepEqual(created.amountChipsPaise, [1_000_000, 2_500_000, 5_000_000], 'chips are stored sorted');
    assert.deepEqual(expect(await post(adm.token, productBody({ title: 'No chips' })), 201).amountChipsPaise, [], 'chips are optional');
    const replay = expect(await post(adm.token, productBody(chips), H), 201);
    assert.equal(replay.productId, created.productId, 'same key → same product, not a duplicate');
    expect(await post(adm.token, productBody({ title: 'Other' }), H), 422, 'IDEMPOTENCY_KEY_REUSED');
    product = created;
  });

  await t.test('products: a live product whose charges would eat the payout is refused (a draft is fine)', async () => {
    const tiny = { minAmountPaise: 100_000, maxAmountPaise: 100_000, amountStepPaise: 100_000 };
    const post = (over) => api('POST', '/api/admin/loan-products', { token: adm.token, headers: idem(), body: productBody({ ...tiny, ...over }) });
    expect(await post({}), 422, 'CHARGES_TOO_HIGH');
    expect(await post({ status: 'draft' }), 201);
  });

  await t.test('products: customers see live products only, with no internal fields', async () => {
    expect(await api('POST', '/api/admin/loan-products', { token: adm.token, headers: idem(), body: productBody({ title: 'Hidden draft', status: 'draft' }) }), 201);
    const { products } = expect(await api('GET', '/api/loans/products', { token: cust.token }), 200);
    assert.ok(products.some((p) => p.productId === product.productId));
    assert.ok(products.every((p) => !/draft/i.test(p.title)));
    for (const p of products) {
      assert.deepEqual(Object.keys(p).sort(), ['amountChipsPaise', 'amountStepPaise', 'description', 'frequencies', 'maxAmountPaise', 'minAmountPaise', 'productId', 'tiers', 'title']);
    }
    expect(await api('GET', '/api/loans/products'), 401);
    expect(await api('GET', '/api/loans/products', { token: adm.token }), 403, 'FORBIDDEN'); // an admin token is not a customer
  });

  await t.test('products: update needs the current version; unpublishing hides the product', async () => {
    const put = (over, token = adm.token) => api('PUT', `/api/admin/loan-products/${product.productId}`, { token, body: { ...productBody(), expectedVersion: product.version, ...over } });
    assert.equal((await put({}, uw.token)).status, 403);
    assert.equal((await put({ expectedVersion: 99 })).status, 409);
    assert.equal((await put({ expectedVersion: undefined })).status, 400);
    const v2 = expect(await put({ title: 'Salary Advance Plus' }), 200);
    assert.equal(v2.version, 2);
    assert.equal(v2.title, 'Salary Advance Plus');
    assert.equal((await put({ title: 'stale' })).status, 409, 'the old version can no longer be used');
    expect(await api('PUT', `/api/admin/loan-products/${product.productId}`, { token: adm.token, body: { ...productBody({ status: 'inactive' }), expectedVersion: 2 } }), 200);
    const { products } = expect(await api('GET', '/api/loans/products', { token: cust.token }), 200);
    assert.ok(!products.some((p) => p.productId === product.productId));
    expect(await api('PUT', `/api/admin/loan-products/${product.productId}`, { token: adm.token, body: { ...productBody(), expectedVersion: 3 } }), 200); // back to live
  });

  await t.test('products: ids are validated before they touch a Firestore path', async () => {
    for (const id of ['x', '..%2Fadmins', 'lp_short', `lp_${'Z'.repeat(24)}`, `ln_${'a'.repeat(24)}`, `lp_${'0'.repeat(24)}`]) {
      assert.equal((await api('GET', `/api/admin/loan-products/${id}`, { token: adm.token })).status, 404, id);
    }
  });

  await t.test('charges: raising a charge past a live product floor is refused and nothing changes; new charges need no code', async () => {
    expect(await api('PUT', '/api/admin/loan-charges/service_charge', { token: adm.token, body: { label: 'Service charge', type: 'fixed', value: 990_000, active: true, expectedVersion: 1 } }), 422, 'CHARGES_TOO_HIGH');
    const { charges } = expect(await api('GET', '/api/admin/loan-charges', { token: adm.token }), 200);
    assert.equal(charges.find((c) => c.code === 'service_charge').value, 5000);
    expect(await api('PUT', '/api/admin/loan-charges/gst_on_fees', { token: adm.token, body: { label: 'GST on fees', type: 'percent', value: 1800, active: true } }), 200);
  });
});
