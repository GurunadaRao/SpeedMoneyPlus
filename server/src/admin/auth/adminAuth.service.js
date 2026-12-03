const { AppError } = require('../../errors');

const publicAdmin = (a) => ({ adminId: a.adminId, email: a.email, name: a.name, role: a.role });

// Dependencies are injected (DIP): the real ones are wired in adminAuth.module.js, tests pass fakes.
//   repo    admin.repository     hasher  lib/passwordHasher
//   tokens  { mint(adminId, role), revokeAll(adminId) }     policy  config.policy
// `account` lets field agents reuse the same password login: repo.findByEmail returns { [key]: profile, credentials }.
const ADMIN = { key: 'admin', id: (a) => a.adminId, view: publicAdmin };

//   twoFactor  optional { isEnabled(id), challenge(id), verifyChallenge(body) -> id }: when an admin has it on, login returns a challenge
function createAdminAuthService({ repo, hasher, tokens, policy, now = () => Date.now(), account = ADMIN, twoFactor = null }) {
  // Compared against when the email is unknown, so unknown-email and wrong-password take the same time.
  let dummy;
  const dummyRecord = () => (dummy ??= hasher.hash('speedmoney-timing-equaliser'));

  async function login({ email, password, ip }) {
    const found = await repo.findByEmail(email);
    const passwordOk = await hasher.verify(password, found ? found.credentials : await dummyRecord());
    if (!found) throw new AppError(401, 'INVALID_CREDENTIALS');

    const { [account.key]: admin, credentials } = found;
    const id = account.id(admin);
    const lockedUntil = credentials.lockedUntil?.toMillis?.() ?? 0;
    // While locked the answer is the generic one, even for the right password: nothing reveals the account exists.
    if (lockedUntil > now()) throw new AppError(401, 'INVALID_CREDENTIALS');

    if (!passwordOk) {
      await repo.recordFailure(id, {
        maxAttempts: policy.adminMaxFailedAttempts,
        lockMs: policy.adminLockMin * 60_000,
        ip,
      });
      throw new AppError(401, 'INVALID_CREDENTIALS');
    }
    // Only someone holding the correct password learns the account state.
    if (admin.status !== 'active') throw new AppError(403, 'ACCOUNT_DISABLED');

    if (twoFactor && await twoFactor.isEnabled(id)) return { twoFactorRequired: true, challengeToken: await twoFactor.challenge(id) };
    await repo.recordSuccess(id, { ip });
    return { customToken: await tokens.mint(id, admin.role), [account.key]: account.view(admin) };
  }

  // Second step of a 2FA sign-in. The password was already checked, but the account is re-checked: it may have been disabled since.
  async function completeLogin(body, { ip } = {}) {
    const id = await twoFactor.verifyChallenge(body);
    const admin = await repo.getAdmin(id);
    if (!admin || admin.status !== 'active') throw new AppError(403, 'ACCOUNT_DISABLED');
    await repo.recordSuccess(id, { ip });
    return { customToken: await tokens.mint(id, admin.role), [account.key]: account.view(admin) };
  }

  // Revokes every refresh token of this admin: all their devices sign out, and the next API call is rejected.
  async function logout(adminId) {
    await tokens.revokeAll(adminId);
    await repo.recordLogout(adminId);
  }

  return { login, completeLogin, logout, publicAdmin: account.view };
}

module.exports = { createAdminAuthService, publicAdmin };
