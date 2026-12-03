// Which browser origins may call the API. Native apps send no Origin header, so this only matters for web builds.
//  - Always allowed: anything in the CORS_ORIGINS allow-list.
//  - Non-production only: any localhost / 127.0.0.1 port, because `flutter run -d chrome` picks a random port.
const LOCAL_DEV = /^https?:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/;

function corsOriginAllowed(origin, { isProd, allowList }) {
  if (!origin) return true; // same-origin / non-browser client
  if (allowList.includes(origin)) return true;
  return !isProd && LOCAL_DEV.test(origin);
}

// Shape expected by the `cors` package's `origin` option.
const corsOriginCheck = (opts) => (origin, cb) => cb(null, corsOriginAllowed(origin, opts));

module.exports = { corsOriginAllowed, corsOriginCheck };
