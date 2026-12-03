// In-process request metrics in the Prometheus text format (K2/K13). Labels use the matched ROUTE PATTERN, never the raw URL,
// so ids and query strings can neither blow up cardinality nor leak into the output.
//   http_requests_total{method,route,status}   http_request_duration_ms (histogram, per route)
// ponytail: per-instance counters; scrape every instance, or move to a push gateway if instances are short-lived.
const BUCKETS = [25, 50, 100, 250, 500, 1000, 2500, 5000];
const counts = new Map(); // `${method}|${route}|${status}` -> n
const hist = new Map(); // route -> { buckets: number[], sum, count }
const startedAt = Date.now();

function record(method, route, status, ms) {
  const k = `${method}|${route}|${status}`;
  counts.set(k, (counts.get(k) || 0) + 1);
  const h = hist.get(route) || { buckets: BUCKETS.map(() => 0), sum: 0, count: 0 };
  BUCKETS.forEach((b, i) => { if (ms <= b) h.buckets[i] += 1; });
  h.sum += ms; h.count += 1;
  hist.set(route, h);
}

const routeOf = (req) => (req.route ? `${req.baseUrl}${req.route.path}`.replace(/\/$/, '') || '/' : 'unmatched');

function middleware(req, res, next) {
  const t = process.hrtime.bigint();
  res.on('finish', () => record(req.method, routeOf(req), res.statusCode, Number(process.hrtime.bigint() - t) / 1e6));
  next();
}

const esc = (s) => JSON.stringify(String(s)).slice(1, -1); // escapes backslash, quote and newline for a label value

function render() {
  const out = ['# TYPE http_requests_total counter'];
  for (const [k, n] of counts) {
    const [method, route, status] = k.split('|');
    out.push(`http_requests_total{method="${esc(method)}",route="${esc(route)}",status="${status}"} ${n}`);
  }
  out.push('# TYPE http_request_duration_ms histogram');
  for (const [route, h] of hist) {
    BUCKETS.forEach((b, i) => out.push(`http_request_duration_ms_bucket{route="${esc(route)}",le="${b}"} ${h.buckets[i]}`));
    out.push(`http_request_duration_ms_bucket{route="${esc(route)}",le="+Inf"} ${h.count}`);
    out.push(`http_request_duration_ms_sum{route="${esc(route)}"} ${h.sum.toFixed(2)}`, `http_request_duration_ms_count{route="${esc(route)}"} ${h.count}`);
  }
  const m = process.memoryUsage();
  out.push('# TYPE process_uptime_seconds gauge', `process_uptime_seconds ${Math.round((Date.now() - startedAt) / 1000)}`,
    '# TYPE process_resident_memory_bytes gauge', `process_resident_memory_bytes ${m.rss}`, '');
  return out.join('\n');
}

const reset = () => { counts.clear(); hist.clear(); };

module.exports = { middleware, render, record, routeOf, reset, BUCKETS };
