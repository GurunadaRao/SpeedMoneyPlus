// MSG91 OTP Widget — server-side calls.
// Ref: https://docs.msg91.com/otp-widget ; endpoint shapes confirmed from the
// Walkover sendotp-kotlin-sdk (POST JSON, widgetId + tokenAuth in the body).
const config = require('../config');
const { AppError } = require('../errors');

const BASE = 'https://control.msg91.com/api/v5/widget';
const TIMEOUT_MS = 8000;

// `retries` is only for sends/resends: a failed connection or a 5xx means no SMS went out, so one more try is safe
// and hides a blip from the customer. A timeout is never retried (the SMS may already be on its way) and verify never is.
async function post(path, body, { retries = 0 } = {}) {
  const { widgetId, tokenAuth } = config.msg91;
  for (let attempt = 0; ; attempt++) {
    let res;
    try {
      res = await fetch(`${BASE}/${path}`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ widgetId, tokenAuth, ...body }),
        signal: AbortSignal.timeout(TIMEOUT_MS),
      });
    } catch (e) {
      if (attempt < retries && e?.name !== 'TimeoutError') continue;
      throw new AppError(502, 'OTP_PROVIDER_UNAVAILABLE');
    }
    if (res.status >= 500 && attempt < retries) continue;
    const json = await res.json().catch(() => ({}));
    const ok = res.ok && json.type !== 'error';
    // MSG91's reason (e.g. "IPBlocked", code 408) so a refusal is diagnosable; never the phone, email or OTP.
    if (!ok) console.warn(`[msg91] ${path} refused: http ${res.status}, ${String(json.message ?? '').slice(0, 120)}${json.code ? ` (code ${json.code})` : ''}`);
    return { ok, json };
  }
}

// retryChannel codes (MSG91 SDK README)
const RETRY_CHANNELS = { sms: 11, voice: 4, email: 3, whatsapp: 12 };

// identifier: phone as "91XXXXXXXXXX" (country code, no '+') or an email.
const msg91Provider = {
  async send(identifier) {
    // NB: `sendOtp` is rejected ("Web requests are not allowed for this widget") for a mobile-integration
    // widget — it must be `sendOtpMobile` (verified against the live API; verifyOtp/retryOtp are shared).
    const { ok, json } = await post('sendOtpMobile', { identifier }, { retries: 1 });
    // reqId comes back in `message` (per the SDK example app).
    if (!ok || !json.message) throw new AppError(502, 'OTP_SEND_FAILED');
    return { reqId: String(json.message) };
  },
  async retry(reqId, channel) {
    const { ok } = await post('retryOtp', { reqId, ...(channel ? { retryChannel: RETRY_CHANNELS[channel] } : {}) }, { retries: 1 });
    if (!ok) throw new AppError(502, 'OTP_RESEND_FAILED');
  },
  async verify(reqId, otp) {
    const { ok, json } = await post('verifyOtp', { reqId, otp: String(otp) });
    return ok && json.type === 'success';
  },
};

// Local dev only (ALLOW_DEV_OTP_BYPASS=true, never in production): no SMS sent, OTP is 123456.
const DEV_OTP = '123456';
const devProvider = {
  async send() {
    return { reqId: 'dev-reqid' };
  },
  async retry() {},
  async verify(_reqId, otp) {
    return String(otp) === DEV_OTP;
  },
};

function getOtpProvider() {
  if (config.devOtpBypass) return devProvider;
  const { widgetId, tokenAuth } = config.msg91;
  if (!widgetId || !tokenAuth) throw new AppError(500, 'OTP_PROVIDER_NOT_CONFIGURED');
  return msg91Provider;
}

module.exports = { getOtpProvider, msg91Provider, devProvider };
