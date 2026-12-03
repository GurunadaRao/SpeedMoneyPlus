// End-to-end tests for the customer app's auth + onboarding flow, in Chrome (mobile viewport).
//
// The stack is isolated from real data and from manual phone testing:
//   - Firebase Auth + Firestore EMULATORS (reused if already running on 9199/8180)
//   - a dedicated API server on :8861 with the dev OTP bypass (code 123456, no SMS) wired to the emulators
//   - the Flutter web build served on :8890 (built with `npm run build:app`)
// Every test uses a unique phone number, so it never collides with accounts from other sessions.
const path = require('node:path');
const { defineConfig, devices } = require('@playwright/test');

const SERVER_DIR = path.resolve(__dirname, '../../server');
const WEB_DIR = path.resolve(__dirname, '../build/web');
const PROJECT_ID = 'v-max-df646'; // must match the app/server Firebase project id

module.exports = defineConfig({
  testDir: './tests',
  timeout: 180_000,
  expect: { timeout: 20_000 },
  workers: 1, // one browser at a time: tests share the emulators and run as one ordered flow
  fullyParallel: false,
  retries: 0,
  reporter: [['list'], ['html', { open: 'never' }]],
  use: {
    baseURL: 'http://127.0.0.1:8890',
    trace: 'retain-on-failure',
    screenshot: 'only-on-failure',
    video: 'retain-on-failure',
  },
  projects: [
    // "Chrome-based emulator": the installed Chrome with Pixel 7 device emulation (viewport, touch, UA).
    { name: 'chrome-pixel7', use: { ...devices['Pixel 7'], channel: 'chrome' } },
  ],
  webServer: [
    {
      command: `firebase emulators:start --only firestore,auth --project ${PROJECT_ID}`,
      cwd: SERVER_DIR,
      port: 9199,
      reuseExistingServer: true,
      timeout: 180_000,
    },
    {
      command: 'node --env-file-if-exists=.env src/server.js',
      cwd: SERVER_DIR,
      url: 'http://127.0.0.1:8861/health',
      reuseExistingServer: false,
      timeout: 60_000,
      env: {
        PORT: '8861',
        NODE_ENV: 'development',
        // Hard-wire the emulators: without these the server would talk to the LIVE Firebase project.
        FIRESTORE_EMULATOR_HOST: '127.0.0.1:8180',
        FIREBASE_AUTH_EMULATOR_HOST: '127.0.0.1:9199',
        ALLOW_DEV_OTP_BYPASS: 'true', // OTP is always 123456
        DEV_RELAX_LIMITS: 'true',
        ENABLE_JOBS: 'false',
      },
    },
    {
      command: `npx http-server "${WEB_DIR}" -p 8890 -c-1 --silent`,
      cwd: __dirname,
      port: 8890,
      reuseExistingServer: true,
      timeout: 60_000,
    },
  ],
});
