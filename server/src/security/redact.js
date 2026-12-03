// Keep sensitive values out of logs and audit metadata. Redacts by key name AND by value shape
// (12-digit Aadhaar-like numbers, PAN-like strings). Defence in depth: callers should not pass PII in the first place.
const SENSITIVE_KEY = /aadhaar|aadhar|password|passcode|secret|token|authorization|privatekey|^pan$|pannumber|^otp$|accountnumber|accountno|bankaccount|^ifsc$/;
const AADHAAR = /\b\d{12}\b/g;
const PAN = /\b[A-Z]{5}\d{4}[A-Z]\b/g;
const MASK = '[REDACTED]';

const redactString = (s) => String(s).replace(AADHAAR, MASK).replace(PAN, MASK);

function redact(v, depth = 0) {
  if (typeof v === 'string') return redactString(v);
  if (!v || typeof v !== 'object' || v instanceof Date) return v;
  if (depth > 8) return MASK;
  if (Array.isArray(v)) return v.map((x) => redact(x, depth + 1));
  return Object.fromEntries(
    Object.entries(v).map(([k, x]) => [k, SENSITIVE_KEY.test(k.replace(/[_-]/g, '').toLowerCase()) ? MASK : redact(x, depth + 1)]),
  );
}

module.exports = { redact, redactString };
