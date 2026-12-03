// Minimal load test (K9): node scripts/loadtest.js <baseUrl> [concurrency=20] [seconds=15] [path=/health/ready]
// Reports requests/s, error rate and latency percentiles. For authenticated flows pass TOKEN=<id token> in the environment.
const [base = 'http://127.0.0.1:8080', conc = '20', secs = '15', path = '/health/ready'] = process.argv.slice(2);
const headers = process.env.TOKEN ? { authorization: `Bearer ${process.env.TOKEN}` } : {};
const lat = []; let errors = 0; const end = Date.now() + Number(secs) * 1000;

async function worker() {
  while (Date.now() < end) {
    const t = performance.now();
    try { const r = await fetch(base + path, { headers }); await r.arrayBuffer(); if (r.status >= 500) errors++; } catch { errors++; }
    lat.push(performance.now() - t);
  }
}
(async () => {
  await Promise.all(Array.from({ length: Number(conc) }, worker));
  lat.sort((a, b) => a - b);
  const p = (q) => lat[Math.min(lat.length - 1, Math.floor(lat.length * q))].toFixed(1);
  console.log(JSON.stringify({ requests: lat.length, rps: +(lat.length / Number(secs)).toFixed(1), errorRate: +(errors / lat.length).toFixed(4), p50ms: +p(0.5), p95ms: +p(0.95), p99ms: +p(0.99) }));
  process.exit(errors / lat.length > 0.01 ? 1 : 0);
})();
