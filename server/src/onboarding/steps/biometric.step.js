const { z } = require('zod');

// Decision #5: shown, skippable; records biometricDecided either way. users.biometricEnabled is written at finalize.
module.exports = {
  schema: z.object({ enabled: z.boolean() }),
  async apply(_ctx, { enabled }) {
    return { stepData: { enabled } };
  },
};
