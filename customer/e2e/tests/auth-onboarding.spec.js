// End-to-end: mobile-OTP auth + onboarding wizard, driven through the real UI in Chrome (Pixel 7 emulation)
// against the real API server and the Firebase emulators. See ../playwright.config.js for the stack.
const { test, expect } = require('@playwright/test');
const h = require('./helpers');

const PROFILE = { first: 'Asha', last: 'Rao', gender: 'Female' };
const ADDRESS = { line1: '12 MG Road, Indiranagar', city: 'Bengaluru', state: 'Karnataka', pincode: '560038' };

test.describe('login screen', () => {
  test('validates the mobile number before calling the server', async ({ page }) => {
    await h.openApp(page);
    await expect(page.getByText('Welcome to SpeedMoney')).toBeVisible();

    await page.getByRole('button', { name: 'Send OTP' }).click();
    await expect(page.getByText('Required')).toBeVisible();

    await h.typeInto(page, h.phoneField(page), '1234567890'); // must start with 6-9
    await page.getByRole('button', { name: 'Send OTP' }).click();
    await expect(page.getByText('Invalid 10-digit number')).toBeVisible();
    await expect(page.getByText('Verify Phone')).toHaveCount(0); // never reached the OTP screen
  });
});

test.describe('OTP screen', () => {
  test('wrong code is rejected, resend is timed, "Change Number" goes back', async ({ page }) => {
    await h.openApp(page);
    await h.requestOtp(page, h.uniquePhone());
    await expect(page.getByText(/Resend in \d+s/)).toBeVisible(); // 30s cooldown shown

    await h.enterOtp(page, '000000');
    await expect(h.toast(page, 'Incorrect code. Please try again.')).toBeVisible();
    await expect(page.getByText('Enter Gmail Address')).toHaveCount(0); // still on the OTP screen

    await page.getByRole('button', { name: 'Change Number' }).click();
    await expect(page.getByText('Welcome to SpeedMoney')).toBeVisible();
  });
});

test.describe('OTP rate limiting', () => {
  test('asking again for the same number within 30s is refused with a clear message', async ({ page }) => {
    const phone = h.uniquePhone();
    await h.openApp(page);
    await h.requestOtp(page, phone);
    await page.getByRole('button', { name: 'Change Number' }).click();
    await expect(page.getByText('Welcome to SpeedMoney')).toBeVisible();

    await h.requestOtpImmediately(page, phone);
    await expect(h.toast(page, /Please wait \d+s before requesting another code\./)).toBeVisible();
    await expect(page.getByText('Verify Phone')).toHaveCount(0); // stayed on the login screen
  });
});

test.describe.serial('new customer: sign up, onboard, sign out, sign back in', () => {
  const phone = h.uniquePhone();
  const email = h.uniqueEmail();

  test('mobile OTP → email OTP → details → address → Home, with correct data stored', async ({ page, request }) => {
    await h.signUpThroughMobileOtp(page, phone);
    await expect(h.toast(page, 'Mobile verified. Welcome to SpeedMoney.')).toBeVisible();

    await h.completeEmailStep(page, email);
    await h.completeDetailsStep(page, PROFILE);
    await h.completeAddressStep(page, ADDRESS);
    await h.waitForHome(page);
    await expect(page.getByText(`${PROFILE.first} ${PROFILE.last}`)).toBeVisible(); // greeting shows the saved name

    // What the server stored (emulator): exactly one account, correct role, complete profile.
    const accounts = await h.authUserByPhone(request, phone);
    expect(accounts).toHaveLength(1);
    expect(JSON.parse(accounts[0].customAttributes)).toEqual({ role: 'customer' });

    const uid = accounts[0].localId;
    const user = await h.firestoreDoc(request, `users/${uid}`);
    expect(user).toMatchObject({
      phone: `+91${phone}`,
      email,
      firstName: PROFILE.first,
      lastName: PROFILE.last,
      gender: 'female',
      accountStatus: 'pending_kyc',
      biometricEnabled: false, // browsers have no biometrics: skipped, recorded as "decided: no"
    });
    expect(user.address).toMatchObject({ line1: ADDRESS.line1, city: ADDRESS.city, state: ADDRESS.state, pincode: ADDRESS.pincode, country: 'IN' });
    expect(user.onboardingCompletedAt).toBeTruthy();
    expect(user.dob).toMatch(/^\d{4}-\d{2}-\d{2}$/);

    const session = await h.firestoreDoc(request, `onboarding_sessions/${uid}`);
    expect(session).toMatchObject({ state: 'completed' });
  });

  test('returning customer signs in with OTP and goes straight to Home (no onboarding)', async ({ page, request }) => {
    // Sign in again on a fresh browser context: nothing is remembered locally.
    await h.openApp(page);
    await h.requestOtp(page, phone);
    await h.enterOtp(page);
    await h.waitForHome(page);
    await expect(page.getByText('Enter Gmail Address')).toHaveCount(0);
    await expect(page.getByText(`${PROFILE.first} ${PROFILE.last}`)).toBeVisible();

    expect(await h.authUserByPhone(request, phone)).toHaveLength(1); // login must not create a second account
  });

  test('sign out returns to the login screen', async ({ page }) => {
    await h.openApp(page);
    await h.requestOtp(page, phone);
    await h.enterOtp(page);
    await h.waitForHome(page);

    await h.signOut(page);
    await expect(page.getByText('Welcome to SpeedMoney')).toBeVisible();
    await expect(h.loanProductsHeading(page)).toHaveCount(0);
  });
});

test.describe('resuming an unfinished sign-up', () => {
  test('reloading the page mid-onboarding returns to the same step (server is the source of truth)', async ({ page }) => {
    await h.signUpThroughMobileOtp(page, h.uniquePhone()); // now at the email step, server state = mobileVerified
    await page.reload();
    await expect(page.getByText('Enter Gmail Address')).toBeVisible({ timeout: 40_000 });
    await expect(page.getByText('Welcome to SpeedMoney')).toHaveCount(0); // not bounced back to login
  });

  test('a later step reached then reloaded resumes there, not at the start', async ({ page }) => {
    await h.signUpThroughMobileOtp(page, h.uniquePhone());
    await h.completeEmailStep(page, h.uniqueEmail()); // server state = emailVerified
    await page.reload();
    await expect(page.getByText('Your Details')).toBeVisible({ timeout: 40_000 });
    await expect(page.getByText('Enter Gmail Address')).toHaveCount(0);
  });
});
