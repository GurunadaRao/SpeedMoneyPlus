// SpeedMoney Cloud Functions (decision D-A). Each trigger fires after a notification document is committed by the API
// server and hands it to src/push.js. Deploy: `firebase deploy --only functions` from the repo root (Blaze plan).
// FUNCTIONS_REGION must be the Firestore database's region (Firestore triggers run there).
const { setGlobalOptions } = require('firebase-functions/v2');
const { onDocumentCreated } = require('firebase-functions/v2/firestore');

setGlobalOptions({ region: process.env.FUNCTIONS_REGION || 'asia-south1', maxInstances: 10 });

// The Admin SDK (Firestore + Messaging pull in gRPC) is loaded on the first push, not at deploy/discovery time: loading
// it up front takes seconds, which slows cold starts and can exceed the 10 s function-discovery limit.
let services;
function admin() {
  if (!services) {
    const { initializeApp } = require('firebase-admin/app');
    initializeApp();
    services = { db: require('firebase-admin/firestore').getFirestore(), messaging: require('firebase-admin/messaging').getMessaging(), deliver: require('./src/push').deliver };
  }
  return services;
}

const push = (event) => {
  if (!event.data) return null;
  const { db, messaging, deliver } = admin();
  return deliver({ db, messaging, path: event.data.ref.path, data: event.data.data() });
};

exports.pushCustomerNotification = onDocumentCreated({ document: 'users/{uid}/notifications/{id}', retry: true }, push);
exports.pushAgentNotification = onDocumentCreated({ document: 'agents/{agentId}/notifications/{id}', retry: true }, push);
exports.pushAdminNotification = onDocumentCreated({ document: 'admin_inbox/{id}', retry: true }, push);
