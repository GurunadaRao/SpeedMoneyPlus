# Module report — P2: admin shell, sign-in, splash

**Status:** done · **Date:** 2026-12-03

## Delivered (archive design)
- **Shell** (`admin/lib/core/shell/admin_shell.dart`): phones — white app bar (logo mark + page title, back on detail pages),
  drawer with profile row (name + role) on top, uppercase section labels, tonal nav tiles with count badges, Logout at the
  bottom. Wide screens — collapsible 264/76 px sidebar (logo + collapse toggle, sections, profile card with logout), top bar
  with "SpeedMoney Plus Admin" caption, page title and the signed-in name pill. Header notification/lock/logout buttons stay
  removed (user request); notifications live in the menu with an unread badge.
- **Sign-in** (`features/auth/presentation/screens/login_screen.dart`): logo + wordmark, "Admin Sign In", pill fields,
  "Forgot Password?" (explains super-admin reset — there is no self-service admin reset on purpose), Sign In.
- **Two-step sign-in (bug fix):** the server answers with a challenge when an admin has 2FA on; the app used to crash
  reading a missing `customToken`. Now: code step (6 digits) or recovery code, wrong code stays on the step,
  expired/used-up challenge returns to email + password, "Back to sign in".
- **Splash:** archive minimal logo fade/scale, 1.8 s, tap to skip.

## Tests (`admin/test/features/auth/admin_login_test.dart`)
validation before any call · trimmed credentials · generic credential error cleared on edit · password hidden until
toggled · 2FA: code required, sent with the challenge · wrong code keeps the step, recovery code path · expired challenge
→ back to sign-in · "Back to sign in". Plus ApiClient error mapping / token / 204 / network cases.

Result: `flutter analyze` No issues · `flutter test` **94 passed**.
