// Date for Firestore TTL fields (expireAt / purgeAt): `days` after `from`.
const inDays = (days, from = new Date()) => new Date(from.getTime() + days * 864e5);

module.exports = { inDays };
