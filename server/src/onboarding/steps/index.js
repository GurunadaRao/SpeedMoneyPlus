// Registry (open/closed): adding a step = add a file here + a TRANSITIONS entry.
module.exports = {
  profile: require('./profile.step'),
  address: require('./address.step'),
  biometric: require('./biometric.step'),
  finalize: require('./finalize.step'),
};
