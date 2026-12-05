// Preloaded by every test script (node --test --require): an unset NODE_ENV means production now, so tests say so.
process.env.NODE_ENV ??= 'test';
// Most fixtures apply without a referral; the "referral is mandatory" rule is tested on its own (loanApplication.test).
process.env.REFERRAL_REQUIRED ??= 'false';
