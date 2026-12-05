// Online payment gateway behind a small interface (Razorpay in production, a fake for tests/dev).
//   createOrder({ orderId, amountPaise })       → { id }               an order the customer pays through checkout
//   createQr({ qrId, amountPaise, closeBy })    → { id, imageUrl }     a single-use UPI QR for one exact amount (agents)
//   parseWebhook(rawBody, signature)            → event object         verifies the HMAC over the RAW body, then parses
//   checkoutSignatureValid(orderId, paymentId, signature) → bool       the signature checkout hands the app
//   closeQr(qrId)                               stops a QR taking payments (cancel); a payment already made still arrives
//   refund(paymentId, amountPaise) → { id }     sends money back to the customer
//   fetchPayment(id) → payment | null;  fetchOrderPayments(orderId) / fetchQrPayments(qrId) → [payment]
// The server always decides the amount; the gateway only ever charges what the server created.
const crypto = require('node:crypto');
const config = require('../config');
const { AppError } = require('../errors');

const sign = (secret, raw) => crypto.createHmac('sha256', secret).update(raw).digest('hex');
const sameHex = (a, b) => typeof b === 'string' && a.length === b.length && crypto.timingSafeEqual(Buffer.from(a), Buffer.from(b));

class BaseGateway {
  constructor({ webhookSecret, keyId, keySecret }) { this.webhookSecret = webhookSecret; this.publicKey = keyId; this.keySecret = keySecret; }

  parseWebhook(raw, signature) {
    if (!Buffer.isBuffer(raw) || !raw.length || typeof signature !== 'string') throw new AppError(401, 'INVALID_SIGNATURE');
    if (!sameHex(sign(this.webhookSecret, raw), signature)) throw new AppError(401, 'INVALID_SIGNATURE');
    try { return JSON.parse(raw.toString('utf8')); } catch { throw new AppError(400, 'INVALID_PAYLOAD'); }
  }

  // Razorpay checkout: signature = HMAC_SHA256(key_secret, "<order_id>|<payment_id>").
  checkoutSignatureValid(orderId, paymentId, signature) {
    return sameHex(sign(this.keySecret, `${orderId}|${paymentId}`), signature);
  }
}

// Keeps "gateway-side" payments in memory; tests (and local dev) play the customer with capture().
class FakeGateway extends BaseGateway {
  constructor(cfg = {}) { super({ ...cfg, keySecret: cfg.keySecret || 'fake-key-secret' }); this.payments = new Map(); this.closedQrs = new Set(); }
  async createOrder({ orderId }) { return { id: `order_fake_${orderId.slice(4)}` }; }
  async createQr({ qrId }) {
    if (this.qrUnavailable) throw new AppError(502, 'PAYMENT_PROVIDER_ERROR'); // tests: an account without the QR feature
    return { id: `qr_fake_${qrId.slice(4)}`, imageUrl: `https://fake.gateway/qr/${qrId}.png` };
  }
  async closeQr(qrId) { this.closedQrs.add(qrId); }
  capture({ orderId = null, qrId = null, amount, status = 'captured' }) {
    const p = { id: `pay_fake_${crypto.randomBytes(7).toString('hex')}`, order_id: orderId, qr_code_id: qrId, amount, status, created_at: Math.floor(Date.now() / 1000) };
    this.payments.set(p.id, p);
    return p;
  }
  async fetchPayment(id) { return this.payments.get(id) ?? null; }
  async fetchOrderPayments(orderId) { return [...this.payments.values()].filter((p) => p.order_id === orderId); }
  async fetchQrPayments(qrId) { return [...this.payments.values()].filter((p) => p.qr_code_id === qrId); }
  async refund(paymentId, amountPaise) {
    const p = this.payments.get(paymentId);
    if (!p || p.status !== 'captured') throw new AppError(502, 'PAYMENT_PROVIDER_ERROR');
    if (amountPaise >= p.amount) p.status = 'refunded';
    return { id: `rfnd_fake_${crypto.randomBytes(6).toString('hex')}`, amount: amountPaise };
  }
}

class RazorpayGateway extends BaseGateway {
  async call(method, path, body) {
    let res;
    try {
      res = await fetch(`https://api.razorpay.com/v1${path}`, {
        method,
        headers: { 'Content-Type': 'application/json', Authorization: `Basic ${Buffer.from(`${this.publicKey}:${this.keySecret}`).toString('base64')}` },
        body: body ? JSON.stringify(body) : undefined,
        signal: AbortSignal.timeout(8000),
      });
    } catch { throw new AppError(502, 'PAYMENT_PROVIDER_UNAVAILABLE'); }
    const json = await res.json().catch(() => ({}));
    // A look-up of something that does not exist is "not found", not an outage (Razorpay answers 400 "id … does not exist").
    if (method === 'GET' && (res.status === 404 || (res.status === 400 && /does not exist/i.test(json?.error?.description ?? '')))) return null;
    if (!res.ok) throw new AppError(502, 'PAYMENT_PROVIDER_ERROR');
    return json;
  }

  async createOrder({ orderId, amountPaise }) {
    const json = await this.call('POST', '/orders', { amount: amountPaise, currency: 'INR', receipt: orderId });
    if (!json?.id) throw new AppError(502, 'PAYMENT_PROVIDER_ERROR');
    return { id: json.id };
  }

  async createQr({ qrId, amountPaise, closeBy }) {
    const json = await this.call('POST', '/payments/qr_codes', {
      type: 'upi_qr', name: 'SpeedMoney Plus', usage: 'single_use', fixed_amount: true, payment_amount: amountPaise,
      close_by: Math.floor(closeBy.getTime() / 1000), notes: { qrId },
    });
    if (!json?.id) throw new AppError(502, 'PAYMENT_PROVIDER_ERROR');
    return { id: json.id, imageUrl: json.image_url };
  }

  async closeQr(qrId) { await this.call('POST', `/payments/qr_codes/${encodeURIComponent(qrId)}/close`); }
  fetchPayment(id) { return this.call('GET', `/payments/${encodeURIComponent(id)}`); }
  async refund(paymentId, amountPaise) {
    const json = await this.call('POST', `/payments/${encodeURIComponent(paymentId)}/refund`, { amount: amountPaise });
    if (!json?.id) throw new AppError(502, 'PAYMENT_PROVIDER_ERROR');
    return { id: json.id, amount: json.amount };
  }
  async fetchOrderPayments(orderId) { return (await this.call('GET', `/orders/${encodeURIComponent(orderId)}/payments`))?.items ?? []; }
  async fetchQrPayments(qrId) { return (await this.call('GET', `/payments/qr_codes/${encodeURIComponent(qrId)}/payments`))?.items ?? []; }
}

let gateway;
function getGateway() {
  if (!gateway) {
    const p = config.payments;
    gateway = p.gateway === 'razorpay' ? new RazorpayGateway(p) : new FakeGateway(p);
  }
  return gateway;
}
const setGateway = (g) => { gateway = g; }; // tests

module.exports = { getGateway, setGateway, FakeGateway, RazorpayGateway, sign };
