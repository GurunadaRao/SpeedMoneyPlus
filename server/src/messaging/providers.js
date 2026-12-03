// Channel providers for outbound messages. A provider is { send({ to, subject?, body, language, msgId }) → { providerId } }.
// A failure throws an Error with `.code` and (optionally) `.transient = true`, which makes the retry job try again.
// No SMS/email/WhatsApp/voice vendor is connected (decision: in-app inbox + FCM push, MSG91 for OTP only). A channel
// without a provider is OFF: messages for it are recorded as suppressed (CHANNEL_NOT_CONFIGURED) — no vendor call, no
// failure, no retries. Connecting a vendor with setProvider() switches that channel on.
const crypto = require('node:crypto');

const notConfigured = (channel) => ({
  unconfigured: true,
  async send() { throw Object.assign(new Error(`no ${channel} provider configured`), { code: 'PROVIDER_NOT_CONFIGURED' }); },
});

// Keeps what it was asked to send; tests (and local dev) read `.sent` and can make the next sends fail.
class FakeProvider {
  constructor() { this.sent = []; this.failWith = null; }
  async send(msg) {
    if (this.failWith) throw Object.assign(new Error(this.failWith.code), this.failWith);
    const providerId = `fake_${crypto.randomBytes(8).toString('hex')}`;
    this.sent.push({ ...msg, providerId });
    return { providerId };
  }
}

const providers = {};
const getProvider = (channel) => providers[channel] ?? (providers[channel] = notConfigured(channel));
const setProvider = (channel, impl) => { providers[channel] = impl ?? notConfigured(channel); };
const isConfigured = (channel) => getProvider(channel).unconfigured !== true;

module.exports = { FakeProvider, getProvider, setProvider, isConfigured };
