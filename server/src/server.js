const app = require('./app');
const config = require('./config');

const server = app.listen(config.port, () => {
  console.log(`speedmoney-server :${config.port} (${config.env})`);
  // Say which Firebase this process really talks to: a dev server on the LIVE project is the classic "works then 401s" trap.
  const live = !config.usingEmulator;
  console.log(`Firebase backend: ${live ? `LIVE project ${config.firebase.projectId || '(default credentials)'}` : `EMULATOR (auth ${process.env.FIREBASE_AUTH_EMULATOR_HOST}, firestore ${process.env.FIRESTORE_EMULATOR_HOST})`}`);
  if (live && !config.isProd) console.warn('WARNING: development server is using the LIVE Firebase project; start with the emulator hosts set for local testing');
  console.log(`OTP provider: ${config.devOtpBypass ? 'DEV BYPASS (code 123456, no SMS)' : 'MSG91'}`);
});

if (config.enableJobs) require('./jobs').start();
// Local device testing: run the PDF worker in this process too (one command to start; and with the memory document store
// a separate worker would keep its PDFs to itself). Production runs the worker as its own process (npm run worker).
if (!config.isProd && config.publicUrl) require('./documents/worker').main();

const shutdown = () => server.close(() => process.exit(0));
process.on('SIGTERM', shutdown);
process.on('SIGINT', shutdown);
