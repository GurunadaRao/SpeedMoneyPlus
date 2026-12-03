# Feature: Authentication
- Purpose: Signs customers in and out, registers new customers, verifies OTPs, resets passwords, and locks the app behind biometrics.
- Folder: lib/features/auth/
- State management: Provider/ChangeNotifier — AuthViewModel (session, currentUser, errorMessage, auth operations) and BiometricSecurityViewModel (device capability, screen-lock preference, lock state), both provided above the router; screens read them with context.read/context.watch.
- Screens: LoginScreen, RegisterScreen, OtpVerifyScreen, ForgotPasswordScreen, AppLockScreen

---
## Screen: LoginScreen
- Route: /auth/login and /login
- Dart file: lib/features/auth/presentation/screens/login_screen.dart (class LoginScreen)
- Purpose: Signs a customer in with an email address or mobile number and a password.

### Elements
| Element | Widget | Behavior / Validation |
| --- | --- | --- |
| Login illustration | Image.asset('assets/images/login-illustrations.png') | Static image above the heading; no interaction. |
| 'Welcome Back' heading and 'Sign in to continue to your account' subtitle | Text | Static. |
| 'Email or mobile number' field | _SmartField (TextEditingController + FocusNode + mail icon) | Accepts either a valid email (RegExp `^[\w-\.]+@([\w-]+\.)+[\w-]{2,4}$`) or a 10-digit number starting 6-9; empty shows inline 'Required', invalid shows 'Please enter a valid email or 10-digit mobile number'; error clears on typing; keyboardType emailAddress with AutofillHints.email; submitting focuses the password field. |
| 'Password' field | _SmartField (TextEditingController + FocusNode + lock icon) | Password is obscured by default; eye/eyeOff GestureDetector toggles a ValueNotifier; empty shows inline 'Required', fewer than 6 characters shows 'Password must be at least 6 characters'; error clears on typing; AutofillHints.password; submitting calls _handleLogin. |
| 'Forgot password?' link | InkWell + Text | Opens /auth/forgot-password with context.push. |
| 'Sign In' button | ElevatedButton | Calls _handleLogin; disabled and replaced by a CircularProgressIndicator while _isSubmitting. |
| "Don't have an account?" / 'Register now' footer | Wrap of Text and InkWell | 'Register now' opens /auth/register with context.push. |
| Success / error message | AppToast.success / AppToast.error (root-overlay snackbar) | Success: 'Signed in successfully. Welcome back.'; failure: authVm.errorMessage or 'Invalid email or password. Please try again.'; an admin returned by a successful login is logged out and shown the same invalid-credentials error. |

### States
- Loading: _isSubmitting is true while authVm.login runs; Sign In button is disabled and shows a spinner.
- Empty: Both fields empty; submitting shows inline 'Required' under each field and does not call the login service.
- Error: Inline validation errors under the fields; failed login or admin account shows AppToast.error with authVm.errorMessage (e.g. 'Invalid email or password. Please try again.' or a network error string from FirebaseAuthDataSource).
- Success: authVm.currentUser set; context.go('/portal/dashboard') and a success toast. A signed-in admin instead gets authVm.logout() and an error toast.
- Offline / permission denied (if applicable): No dedicated offline UI; a failed network request is formatted by AuthViewModel/FirebaseAuthDataSource and surfaced through AppToast.error. Firestore permission-denied on the profile read throws and is likewise shown as an error toast.

### Data
- Reads: AuthViewModel (currentUser, errorMessage) via context.read; local text controllers; login goes through LoginUseCase/AuthRepository.loginWithPassword, which resolves a mobile-number entry by querying users documents by mobileNumber, signs in through FirebaseAuth.signInWithEmailAndPassword, and reads the Firestore users/{uid} profile; OTP-free password login only.
- Writes: authVm.login updates AuthViewModel currentUser/status/errorMessage; the role is read from the verified Firebase ID token claim, not a Firestore profile or SharedPreferences value. authVm.logout for an admin signs out Firebase Auth and clears the cached session; AppRouter.refresh() is triggered by AuthViewModel.notifyListeners().

### Navigation
- Comes from: /splash (context.go('/auth/login') when unauthenticated), the /login alias, router redirect from /portal/* when unauthenticated, RegisterScreen 'Sign in' footer, OtpVerifyScreen 'Change Mobile Number' or back handling, ForgotPasswordScreen 'Log in'/exit, and the router 404 fallback.
- Goes to: /portal/dashboard after a successful non-admin sign-in; /auth/forgot-password via context.push; /auth/register via context.push. The router redirects signed-in non-admin users away from /auth/login and /login to /portal/dashboard; signed-in admins are allowed to stay.

### Notes
- SingleChildScrollView uses ScrollViewKeyboardDismissBehavior.onDrag.
- Email field uses TextInputAction.next and moves focus to the password field; password uses TextInputAction.done and submits directly.
- Admin accounts are rejected at the screen level even when authVm.login reports success.
- Toasts render in the root overlay via AppToast and are tap-to-dismiss.

---
## Screen: RegisterScreen
- Route: /auth/register and /register
- Dart file: lib/features/auth/presentation/screens/register_screen.dart (class RegisterScreen)
- Purpose: Multi-step sign-up wizard that verifies phone and Gmail, collects identity and address details, creates the password, and optionally enables biometric screen lock.

### Elements
| Element | Widget | Behavior / Validation |
| --- | --- | --- |
| Step illustration, title and subtitle | Image.asset via _getStepIllustration(), AnimatedSwitcher + Text via _buildStepTitle()/_buildStepSubtitle() | Changes with _currentStep (0 Create Account, 1 Verify Phone, 2 Enter Gmail Address, 3 Verify Gmail Address, 4 Your Details, 5 Gender & Address, 6 Create Password, 7 Secure Your Account); image has an errorBuilder fallback icon. |
| Step 0 — '10-digit mobile number' field | _buildPillField (TextFormField, phone icon, '+91 ' prefix) | Digits-only formatter, maxLength 10, TextInputAction.done; submitting calls _submitStepOne; inline 'Required' or 'Invalid 10-digit number'; a number reported already registered shows 'Already registered. Please sign in.' |
| Step 0 — 'Send OTP' button | ElevatedButton via _buildPrimaryButton | Calls _submitStepOne; disabled with a spinner while _isSubmitting. Checks isMobileRegistered before spending an SMS, then sends OTP and advances to step 1. |
| Step 0 — "Already have an account? Sign in" footer | Wrap of Text and InkWell | Logs out if authVm.isAuthenticated or FirebaseAuth.currentUser is non-null, then context.pop() if possible, otherwise context.go('/auth/login'). |
| Step 1 — 6-digit phone OTP input | Pinput (autofocus, showCursor, PinputAutovalidateMode.onSubmit) | onCompleted calls _verifyOtp; a PIN shorter than 6 digits shows AppToast.error('Please enter the complete 6-digit OTP'). |
| Step 1 — 'Verify & Proceed' button | ElevatedButton | Calls _verifyOtp; disabled with spinner while _isVerifying. Verified number that is already a customer signs out and returns to step 0 with the already-registered error. |
| Step 1 — resend row | Wrap with Text or InkWell | Shows 'Resend in <n>s' countdown from a 30-second Timer; when _canResend is true, 'Resend OTP' calls authVm.sendOtp and restarts the timer. |
| Step 1 — 'Change Number' | TextButton.icon | Returns to step 0. |
| Step 2 — 'Enter your Gmail address' field | _buildPillField (email keyboard, mail icon) | Submitting calls _submitStepTwoEmail; inline error for empty value or regex failure; registered, disposable, role, or undeliverable addresses are rejected inline with the backend message (validator outage/'unknown'/'risky' verdicts do not block). |
| Step 2 — 'Send Verification Code' button | ElevatedButton | Calls _submitStepTwoEmail; label changes to 'Verifying & Sending...' and disables while _isSubmitting. |
| Step 2 — 'Change Phone Number' | TextButton.icon | Returns to step 0. |
| Step 3 — 6-digit email OTP input | Pinput (autofocus, number keyboard, digits-only) | onCompleted calls _verifyEmailOtp; short PIN shows the same 6-digit toast error. |
| Step 3 — 'Verify Code' button | ElevatedButton | Calls _verifyEmailOtp; label 'Verifying...' and disabled while _isEmailVerifying; success sets _isEmailVerified, cancels the timer and advances to step 4. |
| Step 3 — resend row | Wrap with Text or InkWell | 30-second countdown then 'Resend OTP' calls authVm.resendEmailOtp. |
| Step 3 — 'Change Email Address' | TextButton.icon | Cancels the email timer and returns to step 2. |
| Step 4 — 'First name', 'Last name', 'Date of birth (DD/MM/YYYY)' fields | Section1BioData (shared onboarding widget) | First/last name are required, minimum 2 characters for first name, '@' rejected, and are kept in sync with the full-name controller; DOB field is read-only, opens showDatePicker (firstDate 80 years back, lastDate 18 years back), validates DD/MM/YYYY and minimum age 18; 'Continue' calls _submitDetails → step 5. |
| Step 5 — Gender dropdown | Section2GenderAddress (shared onboarding widget, DropdownButtonFormField) | Items Male, Female, Others; required. |
| Step 5 — address, city, state, pincode fields | Section2GenderAddress (shared onboarding widget) | Address requires at least 5 characters, city required, state dropdown uses indianStates and is required, pincode is digits-only/max 6 and must match `^[1-9]\d{5}$`; 'Continue' calls _submitAddress → step 6; 'Edit my details' calls onBack → step 4. |
| Step 6 — 'Create password' field | _buildPillField with obscureNotifier | Eye/eyeOff toggle; empty shows 'Required', unmet rules show 'Criteria not met'; submitting calls _submitStepFourPassword. |
| Step 6 — password requirements box | _PasswordCriteriaBox (isolated StatefulWidget listening to the controller) | Hidden while empty; shows five chips — '8+ chars', 'A-Z', 'a-z', '0-9', 'Symbol' — with check/x state, and a met/unmet heading. |
| Step 6 — 'Continue' / 'Create Account' button | ElevatedButton | Label depends on BiometricSecurityViewModel.canOfferBiometric; calls _submitStepFourPassword; disabled with spinner while _isSubmitting; if email is not verified it returns to step 2. |
| Step 6 — 'Edit My Details' | TextButton.icon | Returns to step 5. |
| Step 7 — 'Enable <label>' button | ElevatedButton | Calls _chooseBiometric(true), which asks the device to confirm biometrics before enabling; failure shows AppToast.error('<label> was not confirmed. Try again or skip for now.'); success continues to account creation; disabled while _isSubmitting. |
| Step 7 — 'Back' | TextButton.icon | Returns to step 6 when not submitting. |
| Success / error message | AppToast.success / AppToast.error | Success: 'Account created successfully! Welcome to SpeedMoney.'; errors from authVm.errorMessage; an expired verification session shows 'Verification session expired. Please verify the code sent to your phone.', resends SMS OTP and returns to step 1. |

### States
- Loading: _isSubmitting/_isVerifying/_isEmailVerifying drive button spinners and disabled buttons during OTP, email, account creation, and biometric confirmation.
- Empty: Step fields start empty; each step validates on submit (mobile, email, OTP length, names/DOB, gender/address/state/pincode, password rules).
- Error: Inline field errors on steps 0/2/6, Form validators in Section1BioData/Section2GenderAddress, and AppToast.error for OTP, registration, biometric, and expired-session failures.
- Success: Each step advances _currentStep; final success calls authVm.register, optionally authVm.completeOnboarding, then context.go('/portal/dashboard') with a success toast.
- Offline / permission denied (if applicable): isMobileRegistered/checkEmailStatus failures are treated as inconclusive and do not block registration; a failed strict Firestore profile save is reported via AppToast.error('Could not save your profile. Check your connection and try again.') from completeOnboarding; OTP network failures surface authVm.errorMessage in toasts.

### Data
- Reads: AuthViewModel (currentUser, isAuthenticated, errorMessage), BiometricSecurityViewModel (canOfferBiometric, biometricTypeLabel); backend lookups POST /auth/phone-status (isMobileRegistered) and POST /auth/email-status (checkEmailStatus); OTP sends via OtpAuthService/MSG91 widget; OTP verification via MSG91 plus POST /auth/verify-msg91 with purpose 'register' or 'register_email' producing proofs; signOutIfRegistered queries Firestore users by verified mobile and signs out; Section2GenderAddress reads `indianStates` from the loan biodata screen.
- Writes: authVm.sendOtp/verifyRegistrationOtp/sendEmailOtp/verifyEmailOtp/resendEmailOtp store MSG91 request IDs and single-use proofs in AuthRepositoryImpl; authVm.register posts to /auth/register with proofs, signs in with a backend custom token via FirebaseAuth.signInWithCustomToken, and saves users/{uid} with strict then tolerant retry; authVm.completeOnboarding saves the merged profile to users/{uid} and marks onboarding completed; _chooseBiometric writes SharedPreferences keys 'biometric_screen_lock_enabled', 'biometric_user_email', 'biometric_setup_done' through BiometricSecurityViewModel; AuthViewModel refreshes AppRouter; no login timestamp or admin flag is persisted outside the Firebase session.

### Navigation
- Comes from: /auth/login or /login via 'Register now', the /register alias, router redirect of signed-in users, and direct route entry; initState's _resumeIfSignedIn sends an already authenticated user to /portal/dashboard in a post-frame callback.
- Goes to: /portal/dashboard after successful registration; /auth/login via the 'Sign in' footer or step-0 back when context.canPop() is false; step 1 on expired verification session. PopScope (canPop false) walks back one step at a time: 7→6→5→4→2→0/1→0, and from step 0 it logs out and pops or goes to /auth/login. The router redirects signed-in non-admin users away from /auth/register and /register to /portal/dashboard.

### Notes
- PopScope disables the default system back; back is handled per step, with step 7 refusing to go back while submitting.
- Both Pinputs autofocus; the mobile field submits on keyboard 'done', as do the email and password fields; scroll keyboard dismiss behavior is onDrag.
- The biometric step only appears when BiometricSecurityViewModel.canOfferBiometric is true (initialized and biometrics or device screen lock available); otherwise _createAccount runs immediately after the password step.
- Device capability and the setup-done flag are per device, so the biometric step is offered on each sign-up even if a previous account skipped it; on web BiometricAuthService reports no biometrics and authenticate returns true.
- Toasts use the root overlay.

---
## Screen: OtpVerifyScreen
- Route: /auth/otp-verify (query param phone)
- Dart file: lib/features/auth/presentation/screens/otp_verify_screen.dart (class OtpVerifyScreen)
- Purpose: Verifies a 6-digit mobile OTP and signs the customer straight into the portal.

### Elements
| Element | Widget | Behavior / Validation |
| --- | --- | --- |
| Brand mark | BrandLogo (shared widget) | Displays the SpeedMoney logo/wordmark at the top of the card; no tap callback is supplied here. |
| Shield icon | Icon(LucideIcons.shieldCheck) | Static verification badge. |
| 'Verify Mobile Number' heading and 'Enter the 6-digit verification code sent to +91 <phone>' subtitle | Text | Phone is widget.phone from the route query; a 10-digit value is displayed as '12345 67890', missing/unequal-length values fall back to '98765 43210'. |
| 6-digit OTP input | Pinput inside Semantics(label: 'Enter 6-digit verification code') | onCompleted calls _verifyOtp; a PIN shorter than 6 digits shows AppToast.error('Please enter the complete 6-digit OTP'); autovalidates on submit and shows a cursor. |
| 'Verify & Proceed' button | ElevatedButton | Calls _verifyOtp; disabled with a CircularProgressIndicator while _isVerifying. |
| Resend row | Wrap with Text or InkWell | 'Resend in <n>s' countdown from a 30-second Timer; 'Resend OTP' calls authVm.sendOtp(widget.phone ?? ''), shows a success toast, and restarts the timer; failure shows authVm.errorMessage in an error toast. |
| 'Change Mobile Number' | TextButton.icon | context.pop() when possible, otherwise context.go('/auth/login'). |
| Success / error message | AppToast.success / AppToast.error | Success: 'Mobile verified successfully! Welcome to ${AppConstants.appName}.' or 'New OTP sent successfully to +91 <phone>'; failure uses authVm.errorMessage or 'Invalid OTP. Please try again.'. |

### States
- Loading: _isVerifying true disables the Verify button and swaps its label for a spinner.
- Empty: OTP empty; submitting/too-short PIN shows the 6-digit toast error rather than calling the API.
- Error: AppToast.error with authVm.errorMessage or the default invalid-OTP message.
- Success: authVm.verifyOtp sets authenticated, a success toast is shown, then context.go('/portal/dashboard').
- Offline / permission denied (if applicable): No dedicated offline state; OTP/network/provider errors are formatted into authVm.errorMessage and shown as a toast; a missing Firestore profile after the custom-token sign-in signs out and shows the "No registered account found" message from AuthRepositoryImpl.

### Data
- Reads: widget.phone from state.uri.queryParameters['phone']; AuthViewModel (errorMessage); AuthViewModel.verifyOtp → OtpAuthService.verifyOtp (MSG91 with purpose 'login') → POST /auth/verify-msg91 for a backend proof → POST /auth/login-otp for a custom token → FirebaseAuth.signInWithCustomToken → Firestore users/{uid} profile; resend uses AuthViewModel.sendOtp → OtpAuthService.sendOtp via the MSG91 widget.
- Writes: authVm.verifyOtp updates AuthViewModel currentUser/status; OtpAuthService stores the last reqId/mobile; the Firebase custom-token sign-in establishes the session; AuthViewModel.notifyListeners() calls AppRouter.refresh().

### Navigation
- Comes from: /auth/otp-verify is registered in lib/app/router/app_router.dart with the phone query parameter; no context.go/context.push call to this route exists in lib/ — UNKNOWN - check lib/app/router/app_router.dart. The route is exempt from the signed-in-user redirect.
- Goes to: /portal/dashboard after successful verification; /auth/login via 'Change Mobile Number' or PopScope back when context.canPop() is false; otherwise context.pop().

### Notes
- PopScope canPop is false; system back is routed through the same pop-or-login logic as 'Change Mobile Number'.
- The 30-second resend Timer runs from initState and is cancelled in dispose; scroll keyboard dismiss behavior is onDrag.
- If query phone is absent or not 10 digits, the subtitle still shows a fallback number and verification uses an empty phone string, so UNKNOWN - check lib/app/router/app_router.dart for how callers supply phone.

---
## Screen: ForgotPasswordScreen
- Route: /auth/forgot-password
- Dart file: lib/features/auth/presentation/screens/forgot_password_screen.dart (class ForgotPasswordScreen)
- Purpose: Resets a customer's password after a verified mobile OTP, with an option to skip straight to sign-in.

### Elements
| Element | Widget | Behavior / Validation |
| --- | --- | --- |
| Step icon | AnimatedSwitcher + Container/Icon | Smartphone icon on enterMobile, messageSquare on verifyOtp, keyRound on setNewPassword; scales on step change. |
| Step title and subtitle | Text via _buildStepTitle()/_buildStepSubtitle() | 'Forgot Password?' / 'Verification' / 'New Password' with matching instructions; subtitle includes '+91 <phone>' during OTP step. |
| Step 1 — '10-digit mobile number' field | _buildPillField (TextField, '+91 ' prefix, phone keyboard) | Digits-only, maxLength 10, TextInputAction.done; submitting calls _handleSendOtp; empty gives 'Required', invalid gives 'Invalid 10-digit number'; a definite not-registered result shows 'Mobile number is not registered' plus an error toast; the field is pre-filled in a post-frame callback from authVm.currentUser.mobileNumber's last 10 digits when available. |
| Step 1 — 'Send OTP' button | ElevatedButton | Calls _handleSendOtp; disabled with spinner while _isSubmitting; on success starts the 45-second resend timer, advances to verifyOtp, and shows 'Verification code sent to +91 <phone>'. |
| Step 1 — 'Remember your password? Log in' footer | Wrap of Text and InkWell | Calls _exitToAppropriateScreen: context.pop() when possible, else context.go('/portal/dashboard') if a currentUser exists, otherwise /auth/login. |
| Step 2 — 6-digit OTP input | Pinput (autofocus, FittedBox) | onCompleted calls _handleVerifyOtp; fewer than 6 digits shows AppToast.error('Please enter the complete 6-digit code.'). |
| Step 2 — 'Verify Code' button | ElevatedButton | Calls _handleVerifyOtp; disabled with spinner while _isSubmitting; success cancels the timer, advances to setNewPassword, and toasts 'Mobile number verified successfully.' |
| Step 2 — resend row | Wrap with Text or InkWell | 'Resend in <n>s' countdown from a 45-second Timer; 'Resend OTP' calls _handleSendOtp (re-running the registered check and SMS send). |
| Step 2 — 'Change mobile number' | TextButton.icon | Returns to enterMobile. |
| Step 2 — login footer | _buildLoginFooter | Same 'Remember your password? Log in' behavior as step 1. |
| Step 3 — 'New password' field | _buildPillField (TextField with eye/eyeOff suffixGestureDetector) | Obscured by default; TextInputAction.next moves focus to confirm password; errors clear on typing. |
| Step 3 — requirement badges | Wrap of _buildRequirementBadge | Five live badges: '8+ chars', 'Uppercase', 'Lowercase', 'Number', 'Special char'. |
| Step 3 — 'Confirm new password' field | _buildPillField (TextField with eye/eyeOff suffix) | Obscured by default; TextInputAction.done submits via _handleUpdatePassword; empty shows 'Required', mismatch shows 'Passwords do not match'. |
| Step 3 — 'Update Password' button | ElevatedButton | Calls _handleUpdatePassword; validates minimum 8 characters and all five rules before calling authVm.setNewPassword; disabled with spinner while _isSubmitting. |
| Step 3 — 'Skip to Sign In' button | OutlinedButton.icon | Calls _handleSkipToSignIn → authVm.signInAfterReset(phone) → /portal/dashboard on success; disabled while submitting. |
| Success / error message | AppToast.success / AppToast.error | 'Verification code sent to +91 <phone>', 'Mobile number verified successfully.', 'Password updated successfully.' on success; error messages come from authVm.errorMessage or screen defaults including 'No account found with +91 <phone>.' |

### States
- Loading: _isSubmitting controls spinners and disabled buttons on all three steps.
- Empty: Fields start empty (except the optional pre-filled phone); validation runs on submit with inline errors and toasts.
- Error: Inline phone/password errors, password rule badges, and AppToast.error for lookup, OTP, update and sign-in failures.
- Success: Step advances enterMobile → verifyOtp → setNewPassword; after password update, success toast then context.go('/portal/dashboard') if currentUser exists, else /auth/login; skip signs in and goes to /portal/dashboard.
- Offline / permission denied (if applicable): isMobileRegistered returning null (lookup failure) does not block OTP delivery; only a definite false stops the flow; network errors are surfaced via authVm.errorMessage as toasts.

### Data
- Reads: AuthViewModel (currentUser, errorMessage); OtpAuthService/backend lookups POST /auth/phone-status via isMobileRegistered, MSG91 SMS via AuthViewModel.sendResetPasswordOtp → AuthRepositoryImpl.sendOtp, MSG91 verification with purpose 'reset' plus POST /auth/verify-msg91 producing the stored reset proof via verifyResetPasswordOtp; password rule getters evaluate _newPasswordController text locally.
- Writes: AuthRepositoryImpl stores the reset proof; setNewPassword posts /auth/reset-with-proof with the proof and new password, signs in with the returned email via loginWithPassword (which may link an email/password credential in Firebase Auth) and updates AuthViewModel session state; signInAfterReset posts /auth/login-otp, signs in with a custom token, reads users/{uid}, and updates AuthViewModel session state; AuthViewModel.notifyListeners() refreshes AppRouter.

### Navigation
- Comes from: LoginScreen 'Forgot password?' via context.push('/auth/forgot-password'); direct route entry. The route is exempt from the signed-in-user auth redirect.
- Goes to: /portal/dashboard or /auth/login depending on currentUser after a successful password update (and /portal/dashboard after 'Skip to Sign In'); context.pop() or the same dashboard/login choice from the login footer; PopScope back moves verifyOtp → enterMobile and performs nothing from setNewPassword.

### Notes
- PopScope canPop is false; back from the new-password step is deliberately ignored because the OTP step follows it.
- The OTP resend reuses the send-OTP flow, so it rechecks registration before sending.
- After a successful reset the user stays signed in; passwords are held only in Firebase Auth, not Firestore.
- Scroll keyboard dismiss behavior is onDrag; toasts use the root overlay.

---
## Screen: AppLockScreen
- Route: none - shown as a full-screen overlay by SessionManager (Positioned.fill inside a Stack in lib/features/auth/presentation/widgets/session_manager.dart), not a GoRoute.
- Dart file: lib/features/auth/presentation/screens/app_lock_screen.dart (class AppLockScreen)
- Purpose: Blocks the app with a biometric confirmation curtain until the user unlocks or falls back to password sign-in.

### Elements
| Element | Widget | Behavior / Validation |
| --- | --- | --- |
| Shield icon | Icon(LucideIcons.shieldCheck) | Static lock badge. |
| 'SpeedMoney Locked' heading | Text | Static. |
| 'Confirm your <biometricTypeLabel> to continue' subtitle | Text | Label comes from BiometricSecurityViewModel.biometricTypeLabel (Face ID, Fingerprint, Iris or Screen Lock) and changes with the device. |
| 'Unlock with <label>' button | ElevatedButton.icon with fingerprint icon | Calls _triggerBiometrics → bioVm.unlockWithBiometrics(); disabled while bioVm.isAuthenticating; on success calls widget.onUnlocked?.call() and the ViewModel clears isAppLocked so the overlay disappears. Also invoked automatically in initState via a post-frame callback. |
| 'Use password / Sign in as different user' button | TextButton | Calls _handleFallbackLogin: bioVm.unlockSilently(), authVm.logout(), then context.go('/auth/login'). |
| Full-screen barrier | PopScope(canPop: false) wrapping Scaffold | System back is blocked while the curtain is shown. |

### States
- Loading: bioVm.isAuthenticating disables the Unlock button; no spinner is rendered on the curtain itself.
- Empty: N/A - the screen has no input fields.
- Error: No inline error UI; a failed or cancelled biometric prompt simply leaves the curtain in place.
- Success: bioVm.unlockWithBiometrics() clears isAppLocked and SessionManager stops rendering the overlay; widget.onUnlocked is called when supplied (SessionManager's instance passes no callback).
- Offline / permission denied (if applicable): BiometricAuthService.authenticate returns false for unsupported hardware, missing passcode, not-enrolled, locked-out or platform errors, leaving the lock in place; on web it returns true without a native prompt.

### Data
- Reads: context.watch<BiometricSecurityViewModel>() (isAuthenticating, biometricTypeLabel), context.read<AuthViewModel>(); unlock calls BiometricSecurityViewModel.unlockWithBiometrics → BiometricAuthService.authenticate with reason 'Unlock SpeedMoney using your <label>' through the native LocalAuthentication prompt.
- Writes: unlock sets BiometricSecurityViewModel.isAppLocked to false and notifies listeners; fallback calls bioVm.unlockSilently() and authVm.logout() (Firebase sign-out, clears the cached user and OTP proofs), which also refreshes AppRouter.

### Navigation
- Comes from: SessionManager when bioVm.isAppLocked && authVm.isAuthenticated — the lock is set in BiometricSecurityViewModel.init() when the saved preference and email exist, and on app resume by handleLifecycleChange when the app was paused for at least one second and biometrics are enabled; SessionManager also clears a lingering lock after logout.
- Goes to: /auth/login through the fallback button; otherwise no route change — successful unlock removes the overlay and returns the user to the screen underneath (or invokes onUnlocked when provided).

### Notes
- SessionManager renders the overlay with const AppLockScreen() and no onUnlocked callback, so dismissal relies on isAppLocked being cleared.
- Biometric prompt is the OS BiometricPrompt (Android) / LocalAuthentication (iOS); device PIN/pattern/passcode is accepted as the system fallback, while web reports biometric capability as false.
- Back navigation is fully blocked while locked; the curtain clears automatically if AuthViewModel becomes unauthenticated.
