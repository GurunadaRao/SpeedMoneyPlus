const test = require('node:test');
const assert = require('node:assert');
const m = require('../src/ops/metrics');

test('metrics: counted by route pattern, histogram is cumulative, nothing else leaks', () => {
  m.reset();
  m.record('GET', '/api/loans/:loanId', 200, 30);
  m.record('GET', '/api/loans/:loanId', 200, 700);
  m.record('POST', '/api/loans', 422, 10);
  const text = m.render();
  assert.match(text, /http_requests_total\{method="GET",route="\/api\/loans\/:loanId",status="200"\} 2/);
  assert.match(text, /http_requests_total\{method="POST",route="\/api\/loans",status="422"\} 1/);
  assert.match(text, /http_request_duration_ms_bucket\{route="\/api\/loans\/:loanId",le="50"\} 1/);
  assert.match(text, /http_request_duration_ms_bucket\{route="\/api\/loans\/:loanId",le="1000"\} 2/);
  assert.match(text, /http_request_duration_ms_count\{route="\/api\/loans\/:loanId"\} 2/);
  assert.match(text, /process_uptime_seconds \d+/);
});

test('routeOf uses the matched pattern, or "unmatched"', () => {
  assert.equal(m.routeOf({ baseUrl: '/api/loans', route: { path: '/:loanId/kyc' } }), '/api/loans/:loanId/kyc');
  assert.equal(m.routeOf({ baseUrl: '', route: { path: '/health' } }), '/health');
  assert.equal(m.routeOf({ baseUrl: '/api', route: undefined }), 'unmatched');
});
