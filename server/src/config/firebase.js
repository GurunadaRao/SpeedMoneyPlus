const path = require('node:path');
const { initializeApp, getApps, cert } = require('firebase-admin/app');
const { getAuth } = require('firebase-admin/auth');
const { getFirestore, FieldValue, Timestamp } = require('firebase-admin/firestore');
const { getStorage } = require('firebase-admin/storage');
const { getMessaging } = require('firebase-admin/messaging');
const config = require('./index');

// Lazy so the server boots (and unit tests run) without touching Firebase.
function getApp() {
  if (getApps()[0]) return getApps()[0];
  const { projectId, serviceAccountPath } = config.firebase;
  const opts = {};
  if (projectId) opts.projectId = projectId;
  if (serviceAccountPath) {
    opts.credential = cert(require(path.resolve(__dirname, '../..', serviceAccountPath)));
  }
  return initializeApp(opts);
}

module.exports = {
  auth: () => getAuth(getApp()),
  db: () => getFirestore(getApp()),
  storage: () => getStorage(getApp()),
  messaging: () => getMessaging(getApp()),
  FieldValue,
  Timestamp,
};
