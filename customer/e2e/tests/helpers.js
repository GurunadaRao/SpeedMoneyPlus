// Shared helpers for the auth/onboarding E2E tests.
//
// Flutter web paints to a canvas. With ENABLE_SEMANTICS the app also exposes an accessibility tree, which
// Playwright's role/label locators read. Two Flutter-specific rules:
//   1. fill() does NOT reach Flutter text fields -> click to focus, then send real key presses.
//   2. Hidden leftover inputs ("Submit" buttons, empty textboxes) stay in the tree -> use .last() / text waits.
const PROJECT_ID = 'v-max-df646';
const OTP = '123456'; // the test server runs with the dev OTP bypass
const AUTH_EMU = 'http://127.0.0.1:9199';
const FIRESTORE_EMU = 'http://127.0.0.1:8180';
const EMU_AUTH = { Authorization: 'Bearer owner' }; // emulator admin token: bypasses security rules

/** A valid, unique Indian mobile number (starts 6-9, 10 digits) so tests never collide. */
const uniquePhone = () => `9${Math.floor(Math.random() * 1e9).toString().padStart(9, '0')}`;
const uniqueEmail = () => `e2e.${Date.now()}.${Math.floor(Math.random() * 1e4)}@example.com`;

async function typeInto(page, locator, text) {
  await locator.click();
  await page.keyboard.type(text, { delay: 30 });
}

const phoneField = (page) => page.getByRole('textbox', { name: '10-digit mobile number' }).last();

async function openApp(page) {
  await page.goto('/');
  await phoneField(page).waitFor({ timeout: 90_000 }); // splash + Flutter boot + auth state restored
}

/**
 * Toast text is rendered twice by Flutter web: the visible message and a screen-reader announcement
 * (`flt-announcement-polite`). Both are correct; take the first so the locator isn't ambiguous.
 */
const toast = (page, text) => page.getByText(text).first();

/** The "Loan Products" heading. `exact` matters: the empty-state line "No loan products available…" also contains it. */
const loanProductsHeading = (page) => page.getByText('Loan Products', { exact: true });

// The server allows one OTP request per number every 30s (resend cooldown; the app shows a countdown).
// Tests that sign the SAME number in more than once must respect it, so remember when each number last asked.
const OTP_COOLDOWN_MS = 31_000;
const lastOtpRequest = new Map();

/** Login screen -> OTP screen. */
async function requestOtp(page, phone) {
  const wait = (lastOtpRequest.get(phone) ?? 0) + OTP_COOLDOWN_MS - Date.now();
  if (wait > 0) await page.waitForTimeout(wait);
  await typeInto(page, phoneField(page), phone);
  lastOtpRequest.set(phone, Date.now());
  await page.getByRole('button', { name: 'Send OTP' }).click();
  await page.getByText('Verify Phone').waitFor();
}

/** Same as requestOtp but without waiting out the cooldown or expecting success — for testing the cooldown itself. */
async function requestOtpImmediately(page, phone) {
  await typeInto(page, phoneField(page), phone);
  await page.getByRole('button', { name: 'Send OTP' }).click();
}

/** Types the OTP; the 6th digit submits automatically (Pinput onCompleted). */
async function enterOtp(page, code = OTP) {
  await page.keyboard.type(code, { delay: 60 });
}

async function signUpThroughMobileOtp(page, phone) {
  await openApp(page);
  await requestOtp(page, phone);
  await enterOtp(page);
  await page.getByText('Enter Gmail Address').waitFor({ timeout: 30_000 });
}

async function completeEmailStep(page, email) {
  await typeInto(page, page.getByRole('textbox', { name: /Gmail/i }), email);
  await page.getByRole('button', { name: 'Send Verification Code' }).click();
  await page.getByText('Verify Gmail Address').waitFor();
  await enterOtp(page);
  await page.getByText('Your Details').waitFor({ timeout: 30_000 });
}

async function completeDetailsStep(page, { first, last, gender }) {
  await typeInto(page, page.getByRole('textbox', { name: 'First name' }), first);
  await typeInto(page, page.getByRole('textbox', { name: 'Last name' }), last);
  await page.getByRole('textbox', { name: /Date of birth/ }).click();
  await page.getByRole('button', { name: 'OK' }).click(); // picker opens on today-18y, which is the oldest allowed
  await page.getByRole('button', { name: 'Gender' }).click();
  await page.getByRole('menuitem', { name: gender }).click();
  await page.getByRole('button', { name: 'Continue' }).click();
  await page.getByText('Your Address').waitFor({ timeout: 30_000 });
}

async function completeAddressStep(page, { line1, city, state, pincode }) {
  await typeInto(page, page.getByRole('textbox', { name: 'Address' }), line1);
  await typeInto(page, page.getByRole('textbox', { name: 'City' }), city);
  await page.getByRole('button', { name: 'State' }).click();
  await page.getByRole('menuitem', { name: state }).click();
  await typeInto(page, page.getByRole('textbox', { name: 'Pincode' }), pincode);
  await page.getByRole('button', { name: 'Continue' }).click();
}

/** Biometrics are unavailable in a browser, so the app skips that step and finalizes; we land on Home. */
async function waitForHome(page) {
  await loanProductsHeading(page).waitFor({ timeout: 45_000 });
}

/** Profile tab -> Lock App -> "Sign in as a different user" (the app has no direct sign-out button yet). */
async function signOut(page) {
  await page.getByRole('tab', { name: 'Profile' }).click();
  await page.getByRole('button', { name: /Lock App/ }).first().click();
  await page.getByText('SpeedMoney Locked').waitFor();
  await page.getByRole('button', { name: 'Sign in as a different user' }).click();
  await phoneField(page).waitFor({ timeout: 20_000 });
}

// ---- what the server actually stored (read straight from the emulators) ----

async function authUserByPhone(request, phone) {
  const res = await request.get(
    `${AUTH_EMU}/identitytoolkit.googleapis.com/v1/projects/${PROJECT_ID}/accounts:batchGet?maxResults=1000`,
    { headers: EMU_AUTH },
  );
  const users = (await res.json()).users || [];
  return users.filter((u) => u.phoneNumber === `+91${phone}`);
}

async function firestoreDoc(request, path) {
  const res = await request.get(`${FIRESTORE_EMU}/v1/projects/${PROJECT_ID}/databases/(default)/documents/${path}`, { headers: EMU_AUTH });
  if (res.status() === 404) return null;
  const fields = (await res.json()).fields || {};
  const plain = (v) => {
    if (v == null) return null;
    if ('stringValue' in v) return v.stringValue;
    if ('booleanValue' in v) return v.booleanValue;
    if ('integerValue' in v) return Number(v.integerValue);
    if ('timestampValue' in v) return v.timestampValue;
    if ('nullValue' in v) return null;
    if ('mapValue' in v) return Object.fromEntries(Object.entries(v.mapValue.fields || {}).map(([k, x]) => [k, plain(x)]));
    return v;
  };
  return Object.fromEntries(Object.entries(fields).map(([k, v]) => [k, plain(v)]));
}

module.exports = {
  OTP, uniquePhone, uniqueEmail, typeInto, phoneField, openApp, toast, loanProductsHeading, requestOtp, requestOtpImmediately, enterOtp,
  signUpThroughMobileOtp, completeEmailStep, completeDetailsStep, completeAddressStep, waitForHome, signOut,
  authUserByPhone, firestoreDoc,
};
