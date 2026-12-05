// Phone pushes sent by the API server itself (no Cloud Functions, no Blaze plan): it listens for new notification
// documents (customer and agent inboxes, the admin inbox) and hands each one to push.js once its write is committed.
// It also picks up what was written shortly before it started (a restart, or a write the last process missed while
// stopping). push_receipts make every notification go out once, even with several server instances, or with the Cloud
// Functions in functions/ deployed as well.
const { db, messaging: fcm } = require('../config/firebase');
const { deliver } = require('./push');

const CATCH_UP_MS = 15 * 60e3;
// ponytail: a listener keeps every matching document in memory; re-subscribing hourly keeps that to about an hour of
// notifications. Move to a queue (or the Cloud Functions) if an hour of notifications stops fitting in memory.
const RESUBSCRIBE_MS = 60 * 60e3;
const RETRY_MS = [10e3, 60e3];
const RELISTEN_MS = 60e3;

function start({ messaging = fcm(), log = console } = {}) {
  // Logs carry the notification id only: the path holds the owner's uid.
  const send = (path, data, attempt = 0) => deliver({ db: db(), messaging, path, data }).catch((e) => {
    const id = path.split('/').pop();
    if (attempt >= RETRY_MS.length) return log.error(`push: gave up on notification ${id}: ${e.code || e.message}`);
    setTimeout(() => send(path, data, attempt + 1), RETRY_MS[attempt]).unref();
  });
  const onChange = (snap) => snap.docChanges().forEach((c) => { if (c.type === 'added') send(c.doc.ref.path, c.doc.data()); });

  const listen = () => {
    const since = new Date(Date.now() - CATCH_UP_MS);
    const stops = [db().collectionGroup('notifications'), db().collection('admin_inbox')]
      .map((q) => q.where('createdAt', '>=', since).onSnapshot(onChange, onError));
    return () => stops.forEach((s) => s());
  };
  let stop = () => {};
  let retry = null;
  const resubscribe = () => { clearTimeout(retry); retry = null; const old = stop; stop = listen(); old(); };
  // Transient faults are retried inside the SDK; this is a lasting one (e.g. the index is missing or still building).
  function onError(e) {
    log.error(`push: listener stopped, retrying in a minute: ${e.message}`);
    if (!retry) (retry = setTimeout(resubscribe, RELISTEN_MS)).unref();
  }

  stop = listen();
  const timer = setInterval(resubscribe, RESUBSCRIBE_MS);
  timer.unref();
  return () => { clearInterval(timer); clearTimeout(retry); stop(); };
}

module.exports = { start, CATCH_UP_MS };
