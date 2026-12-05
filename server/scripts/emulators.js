// Local development: Firestore + Auth + Functions emulators from the repo's firebase.json (rules, indexes, push
// functions). The push functions send REAL FCM messages (FCM has no emulator), so they get the project's service account
// as Application Default Credentials, read from FIREBASE_SERVICE_ACCOUNT_PATH in server/.env. Usage: npm run emulators
const { spawn } = require('node:child_process');
const path = require('node:path');

try { process.loadEnvFile(path.join(__dirname, '..', '.env')); } catch { /* no .env: push sending is skipped by FCM auth errors */ }
const env = { ...process.env };
if (env.FIREBASE_SERVICE_ACCOUNT_PATH) env.GOOGLE_APPLICATION_CREDENTIALS = path.resolve(__dirname, '..', env.FIREBASE_SERVICE_ACCOUNT_PATH);
const project = env.FIREBASE_PROJECT_ID || 'v-max-df646';
// Seconds. A cold Windows start took >30 s, the push triggers silently failed to load and no push was ever sent.
env.FUNCTIONS_DISCOVERY_TIMEOUT ??= '120';

const args = ['emulators:start', '--only', 'firestore,auth,functions', '--project', project, '--config', path.join(__dirname, '..', '..', 'firebase.json')];
console.log(`[emulators] firebase ${args.join(' ')} (push credentials: ${env.GOOGLE_APPLICATION_CREDENTIALS ? 'service account' : 'none'})`);
const child = spawn('firebase', args, { env, stdio: 'inherit', shell: process.platform === 'win32' });
child.on('exit', (code) => process.exit(code ?? 0));
for (const sig of ['SIGINT', 'SIGTERM']) process.on(sig, () => child.kill(sig));
