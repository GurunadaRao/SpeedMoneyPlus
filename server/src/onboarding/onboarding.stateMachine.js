// Single source of truth for onboarding states/transitions (report §4). Pure — no I/O.
// `mobile` and `email` are not steps: both are proven before /auth/register, which creates the account and its session
// directly at emailVerified. (`mobileVerified` stays in STATES only for sessions created by the earlier phone-only flow.)
const STATES = ['notStarted', 'mobileVerified', 'emailVerified', 'profileCompleted', 'addressCompleted', 'biometricDecided', 'completed', 'abandoned'];

const TRANSITIONS = {
  profile: { from: 'emailVerified', to: 'profileCompleted' },
  address: { from: 'profileCompleted', to: 'addressCompleted' },
  biometric: { from: 'addressCompleted', to: 'biometricDecided' },
  finalize: { from: 'biometricDecided', to: 'completed' },
};

// Returns the target state, or null if `step` is not allowed from `state`.
const next = (state, step) => (TRANSITIONS[step] && TRANSITIONS[step].from === state ? TRANSITIONS[step].to : null);

module.exports = { STATES, TRANSITIONS, next };
