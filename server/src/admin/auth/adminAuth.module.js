// Composition root for admin auth: the only place real dependencies are chosen.
const { auth } = require('../../config/firebase');
const config = require('../../config');
const repo = require('../admin.repository');
const hasher = require('../../lib/passwordHasher');
const { createAdminAuthService } = require('./adminAuth.service');
const twoFactor = require('./twofactor.service');

const tokens = {
  mint: (adminId, role) => auth().createCustomToken(adminId, { role: 'admin', adminRole: role }),
  revokeAll: (adminId) => auth().revokeRefreshTokens(adminId),
};

module.exports = createAdminAuthService({ repo, hasher, tokens, policy: config.policy, twoFactor });
