// Live check of OUR Razorpay gateway code against Razorpay's TEST API (no money moves in test mode).
//   npm run razorpay:check          (reads .env + .env.razorpay-test; refuses anything but rzp_test_ keys)
// What it proves: the keys work, orders are created and match what we asked for, QR codes can be created and closed, payment
// look-ups and refunds fail safely, bad credentials are refused, and our signature checks accept only genuine inputs.
// What it cannot do: capture a payment (that needs a person with a UPI app) — pay the first EMI on
// the phone for that, then `npm run razorpay:check -- --order <order_id>` shows what Razorpay recorded for it.
const crypto = require('node:crypto');
const { RazorpayGateway, sign } = require('../src/loans/gateway');
const config = require('../src/config');

const p = config.payments;
if (p.gateway !== 'razorpay' || !String(p.keyId).startsWith('rzp_test_')) {
  console.error('Run with the Razorpay TEST keys loaded (npm run razorpay:check).'); process.exit(2);
}
const gw = new RazorpayGateway(p);
let failed = 0;
const ok = (name, cond, extra = '') => { console.log(`${cond ? '✔' : '✖'} ${name}${extra ? ` — ${extra}` : ''}`); if (!cond) failed++; };
const rejects = async (fn) => { try { await fn(); return null; } catch (e) { return e; } };

async function main() {
  const orderArg = process.argv.indexOf('--order') > 0 ? process.argv[process.argv.indexOf('--order') + 1] : null;
  if (orderArg) {
    const pays = await gw.fetchOrderPayments(orderArg);
    console.log(`Order ${orderArg}: ${pays.length} payment(s)`);
    for (const x of pays) console.log(`  ${x.id}  ${x.status}  ₹${x.amount / 100}  method=${x.method}  captured=${x.captured}  refunded=${x.amount_refunded}`);
    return;
  }

  // 1. orders
  const receipt = `ord_live_${crypto.randomBytes(6).toString('hex')}`;
  const o = await gw.createOrder({ orderId: receipt, amountPaise: 216667 });
  ok('create order', /^order_/.test(o.id), o.id);
  const raw = await gw.call('GET', `/orders/${o.id}`);
  ok('Razorpay stored the exact amount in paise and INR', raw.amount === 216667 && raw.currency === 'INR', `${raw.amount} ${raw.currency}`);
  ok('our order id is kept as the receipt', raw.receipt === receipt);
  ok('a new order has no payments', (await gw.fetchOrderPayments(o.id)).length === 0);
  ok('minimum order (₹1)', /^order_/.test((await gw.createOrder({ orderId: `ord_live_${crypto.randomBytes(6).toString('hex')}`, amountPaise: 100 })).id));
  const bad = await rejects(() => gw.createOrder({ orderId: 'ord_live_bad', amountPaise: 50 }));
  ok('an amount below ₹1 is refused', bad?.code === 'PAYMENT_PROVIDER_ERROR', bad?.code);

  // 2. UPI QR codes: every customer and agent payment is a single-use QR (our own Pay screen), so they must be enabled.
  let qr = null;
  const qrErr = await rejects(async () => { qr = await gw.createQr({ qrId: `ord_live_${crypto.randomBytes(6).toString('hex')}`, amountPaise: 150000, closeBy: new Date(Date.now() + 15 * 60e3) }); });
  ok('UPI QR codes enabled (needed for every online payment)', !qrErr, qrErr ? 'ask Razorpay to enable "QR Codes" on this account' : qr.id);
  if (qr) {
    ok('QR has an image to show', /^https:\/\//.test(qr.imageUrl ?? ''));
    ok('a new QR has no payments', (await gw.fetchQrPayments(qr.id)).length === 0);
    const closeErr = await rejects(() => gw.closeQr(qr.id));
    ok('QR can be closed (cancel)', !closeErr, closeErr?.code);
  }

  // 3. look-ups and refunds fail safely
  ok('unknown payment id → null (not an error)', (await gw.fetchPayment('pay_doesnotexist0001')) === null);
  const rf = await rejects(() => gw.refund('pay_doesnotexist0001', 100));
  ok('refund of an unknown payment is refused', rf?.code === 'PAYMENT_PROVIDER_ERROR', rf?.code);
  const wrong = new RazorpayGateway({ ...p, keySecret: 'wrong-secret-wrong-secret' });
  const unauth = await rejects(() => wrong.createOrder({ orderId: 'ord_live_x', amountPaise: 100 }));
  ok('wrong credentials are refused', unauth?.code === 'PAYMENT_PROVIDER_ERROR', unauth?.code);

  // 4. our signature checks (pure crypto, same code the server runs)
  const sig = sign(p.keySecret, `${o.id}|pay_AbC123`);
  ok('checkout signature: genuine accepted', gw.checkoutSignatureValid(o.id, 'pay_AbC123', sig));
  ok('checkout signature: other payment id refused', !gw.checkoutSignatureValid(o.id, 'pay_Other99', sig));
  ok('checkout signature: other order refused', !gw.checkoutSignatureValid('order_other', 'pay_AbC123', sig));
  ok('checkout signature: garbage refused', !gw.checkoutSignatureValid(o.id, 'pay_AbC123', 'zz') && !gw.checkoutSignatureValid(o.id, 'pay_AbC123', undefined));
  const body = Buffer.from(JSON.stringify({ event: 'payment.captured', payload: {} }));
  ok('webhook: genuine signature accepted', gw.parseWebhook(body, sign(p.webhookSecret, body)).event === 'payment.captured');
  ok('webhook: tampered body refused', (await rejects(async () => gw.parseWebhook(Buffer.from(`${body}x`), sign(p.webhookSecret, body))))?.code === 'INVALID_SIGNATURE');
  ok('webhook: wrong secret refused', (await rejects(async () => gw.parseWebhook(body, sign('other-secret-other-secret', body))))?.code === 'INVALID_SIGNATURE');
  ok('webhook: missing signature refused', (await rejects(async () => gw.parseWebhook(body, undefined)))?.code === 'INVALID_SIGNATURE');

  console.log(failed ? `\n${failed} check(s) FAILED` : '\nAll live checks passed');
}

main().then(() => process.exit(failed ? 1 : 0), (e) => { console.error('Unexpected error:', e.code || e.message); process.exit(1); });
