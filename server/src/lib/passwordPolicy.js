// One password rule set for sign-up and reset. The app mirrors it for instant feedback; this is the authority.
const { AppError } = require('../errors');

const MAX_LENGTH = 128;
const RULES = [
  [/.{8,}/, 'at least 8 characters'],
  [/[A-Z]/, 'an uppercase letter'],
  [/[a-z]/, 'a lowercase letter'],
  [/[0-9]/, 'a digit'],
  [/[^A-Za-z0-9]/, 'a special character'],
];

// Returns the labels of the rules the password breaks (empty = strong).
const missingRules = (pw) => (typeof pw === 'string' ? RULES.filter(([re]) => !re.test(pw)).map(([, label]) => label) : RULES.map(([, l]) => l));

function assertStrongPassword(pw) {
  if (typeof pw !== 'string' || pw.length > MAX_LENGTH) throw new AppError(400, 'WEAK_PASSWORD', undefined, { missing: ['at most 128 characters'] });
  const missing = missingRules(pw);
  if (missing.length) throw new AppError(400, 'WEAK_PASSWORD', undefined, { missing });
}

module.exports = { assertStrongPassword, missingRules, MAX_LENGTH };
