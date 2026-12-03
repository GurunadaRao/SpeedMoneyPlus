// Credit bureau adapter (I1). The service depends on `pull({ pan, name, phone })` -> { score: 300..900, source }.
//   FakeBureau   deterministic score from the PAN (dev and tests; never used in production)
//   HttpBureau   a generic JSON-over-HTTPS bureau gateway (BUREAU_URL + BUREAU_API_KEY); the vendor contract is mapped here
// Anything else throws AppError(503 BUREAU_UNAVAILABLE) and the risk engine records a soft signal instead of failing.
const crypto = require('node:crypto');
const { AppError } = require('../errors');

class FakeBureau {
  constructor() { this.overrides = new Map(); }
  setScore(pan, score) { this.overrides.set(pan, score); }
  async pull({ pan }) {
    if (this.overrides.has(pan)) return { score: this.overrides.get(pan), source: 'fake' };
    const n = crypto.createHash('sha256').update(pan).digest().readUInt16BE(0);
    return { score: 500 + (n % 400), source: 'fake' }; // 500..899
  }
}

class HttpBureau {
  constructor({ url, apiKey, timeoutMs = 8000 }) { Object.assign(this, { url, apiKey, timeoutMs }); }
  async pull({ pan, name, phone }) {
    let res;
    try {
      res = await fetch(this.url, {
        method: 'POST', headers: { 'content-type': 'application/json', authorization: `Bearer ${this.apiKey}` },
        body: JSON.stringify({ pan, name, phone }), signal: AbortSignal.timeout(this.timeoutMs),
      });
    } catch { throw new AppError(503, 'BUREAU_UNAVAILABLE'); }
    if (!res.ok) throw new AppError(503, 'BUREAU_UNAVAILABLE');
    const body = await res.json().catch(() => ({}));
    if (!Number.isInteger(body.score) || body.score < 300 || body.score > 900) throw new AppError(503, 'BUREAU_UNAVAILABLE');
    return { score: body.score, source: 'bureau' };
  }
}

let instance;
function getBureau() {
  if (!instance) {
    const { BUREAU_URL, BUREAU_API_KEY, NODE_ENV } = process.env;
    if (BUREAU_URL && BUREAU_API_KEY) instance = new HttpBureau({ url: BUREAU_URL, apiKey: BUREAU_API_KEY });
    else if (NODE_ENV === 'production') instance = { pull: async () => { throw new AppError(503, 'BUREAU_UNAVAILABLE'); } };
    else instance = new FakeBureau();
  }
  return instance;
}
const setBureau = (b) => { instance = b; }; // tests

module.exports = { FakeBureau, HttpBureau, getBureau, setBureau };
