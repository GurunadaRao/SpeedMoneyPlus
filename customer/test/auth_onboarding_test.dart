import 'dart:convert';

import 'package:customer/core/network/api_client.dart';
import 'package:customer/core/platform/identity_hints.dart';
import 'package:customer/core/router/app_router.dart';
import 'package:customer/core/widgets/app_toast.dart';
import 'package:customer/features/auth/domain/auth_repository.dart';
import 'package:customer/features/auth/presentation/auth_providers.dart';
import 'package:customer/features/auth/presentation/screens/forgot_password_screen.dart';
import 'package:customer/features/auth/presentation/screens/login_screen.dart';
import 'package:customer/features/auth/presentation/screens/register_screen.dart';
import 'package:customer/features/device/data/device_repository.dart';
import 'package:customer/features/onboarding/data/onboarding_api_repository.dart';
import 'package:customer/features/onboarding/domain/onboarding_models.dart';
import 'package:customer/features/onboarding/presentation/onboarding_providers.dart';
import 'package:customer/features/onboarding/presentation/screens/onboarding_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pinput/pinput.dart';

const _pw = 'Strong-Pass1!';

class FakeAuthRepo implements AuthRepository {
  final calls = <String>[];

  /// Error to throw from the named call (once).
  final failures = <String, ApiException>{};

  void _maybeFail(String name) {
    final e = failures.remove(name);
    if (e != null) throw e;
  }

  @override
  Future<void> signInWithPassword(String email, String password) async {
    calls.add('signin:$email:$password');
    _maybeFail('signin');
  }

  @override
  Future<String> startPhoneOtp(String mobile, OtpPurpose purpose) async {
    calls.add('phone:$mobile:${purpose.wire}');
    _maybeFail('phone');
    return 'prf_phone_challenge';
  }

  @override
  Future<void> resendPhoneOtp(String proofId) async => calls.add('resend');

  @override
  Future<String> verifyPhoneOtp(String proofId, String otp) async {
    calls.add('verifyPhone:$otp');
    return 'prf_phone_proof';
  }

  @override
  Future<String> startEmailOtp(String phoneProof, String email) async {
    calls.add('email:$phoneProof:$email');
    _maybeFail('email');
    return 'prf_email_challenge';
  }

  @override
  Future<void> resendEmailOtp(String proofId) async => calls.add('resendEmail');

  @override
  Future<String> verifyEmailOtp(String proofId, String otp) async {
    calls.add('verifyEmail:$otp');
    return 'prf_email_proof';
  }

  @override
  Future<void> register({required String phoneProof, required String emailProof, required String password}) async {
    calls.add('register:$phoneProof:$emailProof:$password');
    _maybeFail('register');
  }

  @override
  Future<String> resetPassword({required String phoneProof, required String newPassword}) async {
    calls.add('reset:$phoneProof:$newPassword');
    _maybeFail('reset');
    return 'asha@example.com';
  }

  @override
  Future<void> signInWithResetProof(String phoneProof) async => calls.add('skip:$phoneProof');
}

class FakeOnboarding extends OnboardingNotifier {
  FakeOnboarding(this.status);

  final OnboardingStatus status;

  @override
  Future<OnboardingSnapshot?> build() async => OnboardingSnapshot(status: status);
}

/// The phone's Google pickers, faked: no SIM number offered; the account chooser returns [email] (null = dismissed).
class _Hints extends IdentityHints {
  const _Hints({this.email_ = 'Asha@Example.com'});

  final String? email_;
  @override
  Future<String?> phone() async => null;
  @override
  Future<String?> email() async => email_;
}

Widget _app(FakeAuthRepo repo, {String initial = AppRoutes.login, IdentityHints hints = const _Hints()}) {
  final router = GoRouter(
    initialLocation: initial,
    routes: [
      GoRoute(path: AppRoutes.login, builder: (_, _) => const LoginScreen()),
      GoRoute(path: AppRoutes.register, builder: (_, _) => const RegisterScreen()),
      GoRoute(path: AppRoutes.forgotPassword, builder: (_, _) => const ForgotPasswordScreen()),
    ],
  );
  return ProviderScope(
    overrides: [authRepositoryProvider.overrideWithValue(repo), identityHintsProvider.overrideWithValue(hints)],
    child: MaterialApp.router(scaffoldMessengerKey: rootMessengerKey, routerConfig: router),
  );
}

/// OTP screens run a resend countdown, so pumpAndSettle never settles: advance time by hand.
Future<void> _step(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

Finder get _pin => find.descendant(of: find.byType(Pinput), matching: find.byType(EditableText));

Future<void> _tapText(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text));
  await tester.tap(find.text(text));
  await _step(tester);
}

Future<void> _phoneAndCode(WidgetTester tester, String mobile) async {
  await tester.enterText(find.byType(TextFormField).first, mobile);
  await _tapText(tester, 'Send OTP');
  await tester.enterText(_pin, '127430'); // the 6th digit auto-submits
  await _step(tester);
}

/// Password, Continue, then the confirmation on its own step.
Future<void> _passwords(WidgetTester tester, String label) async {
  await tester.enterText(find.byType(TextFormField).first, _pw);
  await _tapText(tester, 'Continue');
  expect(find.text('Confirm password'), findsOneWidget);
  await tester.enterText(find.byType(TextFormField).first, _pw);
  await _tapText(tester, label);
}

/// The email field only takes the Google account chooser's answer: tap it.
Future<void> _chooseEmail(WidgetTester tester) async {
  await tester.tap(find.byType(TextFormField).first);
  await _step(tester);
}

Future<void> _toPasswordStage(WidgetTester tester) async {
  await _phoneAndCode(tester, '6300614592');
  await _chooseEmail(tester);
  await _tapText(tester, 'Send Verification Code');
  await tester.enterText(_pin, '654321');
  await _step(tester);
}

/// Disposes the screens so their countdown timers are cancelled.
Future<void> _done(WidgetTester tester) => tester.pumpWidget(const SizedBox());

void main() {
  group('LoginScreen (email + password)', () {
    testWidgets('validates before calling the server', (tester) async {
      final repo = FakeAuthRepo();
      await tester.pumpWidget(_app(repo));
      await _tapText(tester, 'Sign In');
      expect(find.text('Required'), findsNWidgets(2));

      await tester.enterText(find.byType(TextFormField).first, 'not-an-email');
      await tester.enterText(find.byType(TextFormField).last, 'x');
      await _tapText(tester, 'Sign In');
      expect(find.text('Enter a valid email address'), findsOneWidget);
      expect(repo.calls, isEmpty);
    });

    testWidgets('signs in with the trimmed email', (tester) async {
      final repo = FakeAuthRepo();
      await tester.pumpWidget(_app(repo));
      await tester.enterText(find.byType(TextFormField).first, '  asha@example.com ');
      await tester.enterText(find.byType(TextFormField).last, _pw);
      await _tapText(tester, 'Sign In');
      expect(repo.calls, ['signin:asha@example.com:$_pw']);
    });

    testWidgets('wrong credentials show one generic message', (tester) async {
      final repo = FakeAuthRepo()..failures['signin'] = ApiException(401, 'INVALID_CREDENTIALS');
      await tester.pumpWidget(_app(repo));
      await tester.enterText(find.byType(TextFormField).first, 'asha@example.com');
      await tester.enterText(find.byType(TextFormField).last, 'Wrong-pass1!');
      await _tapText(tester, 'Sign In');
      expect(find.text('Invalid email or password. Please try again.'), findsOneWidget);
    });

    testWidgets('links open register and forgot password', (tester) async {
      await tester.pumpWidget(_app(FakeAuthRepo()));
      await _tapText(tester, 'Register now');
      expect(find.text('Create Account'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_app(FakeAuthRepo()));
      await _tapText(tester, 'Forgot password?');
      expect(find.text('Forgot Password'), findsOneWidget);
      await _done(tester);
    });
  });

  group('RegisterScreen', () {
    testWidgets('mobile OTP → email OTP → password creates the account with both proofs', (tester) async {
      final repo = FakeAuthRepo();
      await tester.pumpWidget(_app(repo, initial: AppRoutes.register));

      await _phoneAndCode(tester, '6300614592');
      expect(find.text('Enter Email Address'), findsOneWidget);

      await _chooseEmail(tester);
      await _tapText(tester, 'Send Verification Code');
      expect(find.text('Verify Email Address'), findsOneWidget);
      await tester.enterText(_pin, '654321');
      await _step(tester);
      expect(find.text('Set Password'), findsOneWidget);

      await _passwords(tester, 'Create Account');
      expect(repo.calls, [
        'phone:6300614592:register',
        'verifyPhone:127430',
        'email:prf_phone_proof:asha@example.com',
        'verifyEmail:654321',
        'register:prf_phone_proof:prf_email_proof:$_pw',
      ]);
      await _done(tester);
    });

    testWidgets('email comes only from the Google account chooser and cannot be typed', (tester) async {
      final repo = FakeAuthRepo();
      await tester.pumpWidget(_app(repo, initial: AppRoutes.register));
      await _phoneAndCode(tester, '6300614592');
      final field = tester.widget<TextField>(find.byType(TextField).first);
      expect(field.readOnly, isTrue, reason: 'no typing or editing');
      await _chooseEmail(tester);
      expect(find.text('asha@example.com'), findsOneWidget, reason: 'the chosen account, lower-cased');
      await _done(tester);
    });

    testWidgets('dismissing the Google account chooser asks for an account and sends nothing', (tester) async {
      final repo = FakeAuthRepo();
      await tester.pumpWidget(_app(repo, initial: AppRoutes.register, hints: const _Hints(email_: null)));
      await _phoneAndCode(tester, '6300614592');
      await _chooseEmail(tester);
      expect(find.text('Choose a Google account on this phone to continue'), findsOneWidget);
      await _tapText(tester, 'Send Verification Code');
      expect(repo.calls.where((c) => c.startsWith('email:')), isEmpty);
      await _done(tester);
    });

    testWidgets('mobile: "Enter number manually" lets the customer type the number', (tester) async {
      final repo = FakeAuthRepo();
      await tester.pumpWidget(_app(repo, initial: AppRoutes.register));
      expect(find.text('Enter number manually'), findsOneWidget);
      await _tapText(tester, 'Enter number manually');
      expect(find.text('Enter number manually'), findsNothing);
      await tester.enterText(find.byType(TextFormField).first, '6300614592');
      await _tapText(tester, 'Send OTP');
      expect(repo.calls.first, 'phone:6300614592:register');
      await _done(tester);
    });

    testWidgets('"Already have an account? Sign in" shows only on the mobile-number step', (tester) async {
      final repo = FakeAuthRepo();
      await tester.pumpWidget(_app(repo, initial: AppRoutes.register));
      const link = 'Already have an account? Sign in';
      expect(find.text(link), findsOneWidget, reason: 'mobile-number step');
      await tester.enterText(find.byType(TextFormField).first, '6300614592');
      await _tapText(tester, 'Send OTP');
      expect(find.text('Verify Phone'), findsOneWidget);
      expect(find.text(link), findsNothing, reason: 'phone code step');
      await tester.enterText(_pin, '127430');
      await _step(tester);
      expect(find.text('Enter Email Address'), findsOneWidget);
      expect(find.text(link), findsNothing, reason: 'email step');
      await _done(tester);
    });

    testWidgets('a registered number is refused before any code is sent', (tester) async {
      final repo = FakeAuthRepo()..failures['phone'] = ApiException(409, 'PHONE_IN_USE');
      await tester.pumpWidget(_app(repo, initial: AppRoutes.register));
      await tester.enterText(find.byType(TextFormField).first, '6300614592');
      await _tapText(tester, 'Send OTP');
      expect(find.text('This mobile number is already registered. Please sign in instead.'), findsOneWidget);
      expect(find.text('Verify Phone'), findsNothing);
    });

    testWidgets('a weak password never reaches the server', (tester) async {
      final repo = FakeAuthRepo();
      await tester.pumpWidget(_app(repo, initial: AppRoutes.register));
      await _toPasswordStage(tester);
      await tester.enterText(find.byType(TextFormField).first, 'weakpass');
      await _tapText(tester, 'Continue');
      expect(find.text('Password does not meet all the rules below'), findsOneWidget);
      expect(find.text('Confirm password'), findsNothing); // stays on the password step
      expect(repo.calls.where((c) => c.startsWith('register')), isEmpty);
      await _done(tester);
    });

    testWidgets('an expired verification restarts at the mobile step', (tester) async {
      final repo = FakeAuthRepo()..failures['register'] = ApiException(400, 'INVALID_PROOF');
      await tester.pumpWidget(_app(repo, initial: AppRoutes.register));
      await _toPasswordStage(tester);
      await _passwords(tester, 'Create Account');
      expect(find.text('Send OTP'), findsOneWidget);
      await _done(tester);
    });

    // Regression: the 6th digit auto-submits; tapping the button in the same frame must not verify twice.
    testWidgets('code completing and the button tapped in the same frame verifies once', (tester) async {
      final repo = FakeAuthRepo();
      await tester.pumpWidget(_app(repo, initial: AppRoutes.register));
      await tester.enterText(find.byType(TextFormField).first, '6300614592');
      await _tapText(tester, 'Send OTP');
      await tester.enterText(_pin, '127430');
      await tester.tap(find.text('Verify & Proceed'));
      await _step(tester);
      expect(repo.calls.where((c) => c.startsWith('verifyPhone')).length, 1);
      await _done(tester);
    });
  });

  group('ForgotPasswordScreen', () {
    testWidgets('mobile OTP → new password → signed in with it', (tester) async {
      final repo = FakeAuthRepo();
      await tester.pumpWidget(_app(repo, initial: AppRoutes.forgotPassword));
      await _phoneAndCode(tester, '6300614592');
      expect(find.text('Set New Password'), findsOneWidget);
      await _passwords(tester, 'Update Password');
      expect(repo.calls, [
        'phone:6300614592:reset',
        'verifyPhone:127430',
        'reset:prf_phone_proof:$_pw',
        'signin:asha@example.com:$_pw',
      ]);
      await _done(tester);
    });

    testWidgets('mismatched confirmation is caught before the server', (tester) async {
      final repo = FakeAuthRepo();
      await tester.pumpWidget(_app(repo, initial: AppRoutes.forgotPassword));
      await _phoneAndCode(tester, '6300614592');
      await tester.enterText(find.byType(TextFormField).first, _pw);
      await _tapText(tester, 'Continue');
      await tester.enterText(find.byType(TextFormField).first, 'Other-Pass1!');
      await _tapText(tester, 'Update Password');
      expect(find.text('Passwords do not match'), findsOneWidget);
      expect(repo.calls.where((c) => c.startsWith('reset')), isEmpty);
      await _done(tester);
    });

    testWidgets('Skip & Sign In uses the verified code, password unchanged', (tester) async {
      final repo = FakeAuthRepo();
      await tester.pumpWidget(_app(repo, initial: AppRoutes.forgotPassword));
      await _phoneAndCode(tester, '6300614592');
      await _tapText(tester, 'Skip & Sign In');
      expect(repo.calls, ['phone:6300614592:reset', 'verifyPhone:127430', 'skip:prf_phone_proof']);
      await _done(tester);
    });

    testWidgets('an unknown number is refused before any code is sent', (tester) async {
      final repo = FakeAuthRepo()..failures['phone'] = ApiException(404, 'USER_NOT_FOUND');
      await tester.pumpWidget(_app(repo, initial: AppRoutes.forgotPassword));
      await tester.enterText(find.byType(TextFormField).first, '6300614592');
      await _tapText(tester, 'Send OTP');
      expect(find.text('No account found for this mobile number.'), findsOneWidget);
    });
  });

  group('OnboardingScreen follows the server status', () {
    final cases = {
      OnboardingStatus.emailVerified: 'Your Details', // where every new account starts
      OnboardingStatus.mobileVerified: 'Your Details', // legacy sessions
      OnboardingStatus.profileCompleted: 'Your Address',
    };
    for (final entry in cases.entries) {
      testWidgets('${entry.key.name} → "${entry.value}"', (tester) async {
        await tester.pumpWidget(ProviderScope(
          overrides: [onboardingProvider.overrideWith(() => FakeOnboarding(entry.key))],
          child: const MaterialApp(home: OnboardingScreen()),
        ));
        await tester.pumpAndSettle();
        expect(find.text(entry.value), findsOneWidget);
      });
    }
  });

  group('ApiClient token refresh', () {
    test('a 401 is retried once with a fresh token before the session is dropped', () async {
      final seen = <String>[];
      var dropped = 0;
      final c = ApiClient(
        baseUrl: 'http://test',
        tokenProvider: () async => 'stale',
        tokenRefresher: () async => 'fresh',
        onUnauthenticated: () => dropped++,
        client: MockClient((r) async {
          seen.add('${r.headers['Authorization']}|${r.headers['Idempotency-Key']}');
          return r.headers['Authorization'] == 'Bearer fresh'
              ? http.Response(jsonEncode({'state': 'profileCompleted'}), 200)
              : http.Response(jsonEncode({'error': {'code': 'UNAUTHENTICATED'}}), 401);
        }),
      );
      expect((await c.post('/api/onboarding/profile', idempotencyKey: 'k' * 12))['state'], 'profileCompleted');
      expect(seen, ['Bearer stale|${'k' * 12}', 'Bearer fresh|${'k' * 12}']); // same idempotency key on the retry
      expect(dropped, 0);
    });

    test('a 401 that survives the refresh signs out', () async {
      var dropped = 0;
      final c = ApiClient(
        baseUrl: 'http://test',
        tokenProvider: () async => 'stale',
        tokenRefresher: () async => 'fresh',
        onUnauthenticated: () => dropped++,
        client: MockClient((_) async => http.Response(jsonEncode({'error': {'code': 'UNAUTHENTICATED'}}), 401)),
      );
      await expectLater(c.get('/api/profile'), throwsA(isA<ApiException>().having((e) => e.status, 'status', 401)));
      expect(dropped, 1);
    });
  });

  group('ApiClient', () {
    ApiClient client(MockClientHandler h) => ApiClient(
          baseUrl: 'http://test',
          tokenProvider: () async => 'tok',
          client: MockClient(h),
        );

    test('sends bearer token + idempotency key; maps errors to codes and copy', () async {
      late http.Request seen;
      final ok = client((r) async {
        seen = r;
        return http.Response(jsonEncode({'state': 'emailVerified'}), 200);
      });
      await ok.post('/x', body: {'a': 1}, idempotencyKey: 'k' * 12);
      expect(seen.headers['Authorization'], 'Bearer tok');
      expect(seen.headers['Idempotency-Key'], 'k' * 12);

      final bad = client((_) async =>
          http.Response(jsonEncode({'error': {'code': 'OTP_COOLDOWN', 'retryAfterSec': 12}}), 429));
      await expectLater(
        bad.post('/x'),
        throwsA(isA<ApiException>().having((e) => e.retryAfterSec, 'retryAfterSec', 12).having((e) => e.code, 'code', 'OTP_COOLDOWN')),
      );

      final down = client((_) async => throw http.ClientException('offline'));
      await expectLater(down.post('/x'), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'NETWORK')));
    });

    test('unauthenticated calls need no token; authenticated calls without one fail fast', () async {
      final c = ApiClient(baseUrl: 'http://test', tokenProvider: () async => null, client: MockClient((_) async => http.Response('{}', 200)));
      await c.post('/public', authenticated: false);
      await expectLater(c.post('/private'), throwsA(isA<ApiException>().having((e) => e.status, 'status', 401)));
    });
  });

  group('OnboardingApiRepository', () {
    test('step retry reuses the same Idempotency-Key until it succeeds', () async {
      final keys = <String>[];
      var calls = 0;
      final api = ApiClient(
        baseUrl: 'http://test',
        tokenProvider: () async => 'tok',
        client: MockClient((r) async {
          keys.add(r.headers['Idempotency-Key']!);
          return ++calls == 1
              ? http.Response(jsonEncode({'error': {'code': 'INTERNAL'}}), 500)
              : http.Response(jsonEncode({'state': 'profileCompleted'}), 200);
        }),
      );
      final repo = OnboardingApiRepository(api, DeviceRepository(api));
      const input = ProfileInput(firstName: 'Asha', lastName: 'Rao', dob: '1995-04-12', gender: 'female');

      await expectLater(repo.submitProfile(input), throwsA(isA<ApiException>()));
      expect(await repo.submitProfile(input), OnboardingStatus.profileCompleted);
      expect(keys.length, 2);
      expect(keys[0], keys[1]);

      await repo.submitProfile(input); // a new action after success gets a fresh key
      expect(keys[2], isNot(keys[0]));
    });
  });
}
