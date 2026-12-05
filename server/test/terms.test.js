const test = require('node:test');
const assert = require('node:assert');
const express = require('express');

test('terms: clauses 3.1 to 3.13 in order, each with a title and text', () => {
  const t = require('../src/content/terms.v1.json');
  assert.equal(t.version, 'v1');
  assert.deepEqual(t.clauses.map((c) => c.number), Array.from({ length: 13 }, (_, i) => `3.${i + 1}`));
  for (const c of t.clauses) {
    assert.ok(c.title.trim() && c.paragraphs.length && c.paragraphs.every((p) => p.trim()), `clause ${c.number} complete`);
  }
});

test('GET /api/terms is public and cacheable', async (t) => {
  const server = express().use('/api/terms', require('../src/content/terms.routes')).listen(0);
  t.after(() => server.close());
  const r = await fetch(`http://127.0.0.1:${server.address().port}/api/terms`, { headers: { Connection: 'close' } });
  assert.equal(r.status, 200);
  assert.match(r.headers.get('cache-control'), /public/);
  const body = await r.json();
  assert.equal(body.clauses.length, 13);
  assert.equal(body.clauses[3].title, 'Interest Rate and Calculation');
});
