// Manual check against the REAL MSG91 widget (dev bypass forced off). Sends a real SMS on `send`.
//   node --env-file=.env scripts/msg91-live.js send   9876543210
//   node --env-file=.env scripts/msg91-live.js verify <reqId> <otp>
//   node --env-file=.env scripts/msg91-live.js retry  <reqId> [sms|voice|whatsapp]
delete process.env.ALLOW_DEV_OTP_BYPASS; // must happen before config loads
const { getOtpProvider } = require('../src/lib/msg91');
const { phone, toMsg91Identifier } = require('../src/lib/validators');

const [cmd, a, b] = process.argv.slice(2);
(async () => {
  const p = getOtpProvider();
  if (cmd === 'send') {
    const e164 = phone.parse(a);
    console.log('sending to', e164);
    console.log(await p.send(toMsg91Identifier(e164)));
  } else if (cmd === 'verify') {
    console.log('verified:', await p.verify(a, b));
  } else if (cmd === 'retry') {
    await p.retry(a, b);
    console.log('retry accepted');
  } else {
    console.log('usage: send <phone> | verify <reqId> <otp> | retry <reqId> [channel]');
  }
})().catch((e) => console.error('FAILED:', e.code || e.message));
