// Masked forms shown in responses and stored next to (never instead of) the encrypted originals.
const last4 = (s) => String(s).slice(-4);
const x = (n) => 'X'.repeat(Math.max(0, n));

module.exports = {
  maskAadhaar: (n) => `XXXX XXXX ${last4(n)}`,
  maskPan: (n) => `${x(String(n).length - 4)}${last4(n)}`,
  maskAccount: (n) => `${x(String(n).length - 4)}${last4(n)}`,
  maskPhone: (n) => `XXXXXX${last4(n)}`,
};
