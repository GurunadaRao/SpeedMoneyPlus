import 'dart:convert';

import 'package:admin/core/network/api_client.dart';
import 'package:admin/features/auth/domain/admin_auth_repository.dart';
import 'package:admin/features/auth/presentation/auth_providers.dart';
import 'package:admin/features/auth/presentation/screens/login_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

class _FakeRepo implements AdminAuthRepository {
  _FakeRepo({this.failWith, this.challenge, this.codeFailure});

  final ApiException? failWith;

  /// Non-null = this admin has two-step sign-in on.
  final String? challenge;

  /// Error the second step throws (once).
  ApiException? codeFailure;
  final calls = <({String email, String password})>[];
  final codes = <String>[];

  @override
  Future<String?> signIn({required String email, required String password}) async {
    calls.add((email: email, password: password));
    if (failWith != null) throw failWith!;
    return challenge;
  }

  @override
  Future<void> completeTwoFactor({required String challengeToken, String? code, String? recoveryCode}) async {
    codes.add('$challengeToken:${code ?? 'rc=$recoveryCode'}');
    final f = codeFailure;
    codeFailure = null;
    if (f != null) throw f;
  }

  @override
  Future<AdminProfile> currentProfile() => throw UnimplementedError();

  @override
  Future<void> revokeSession() async {}
}

ProviderContainer _container(_FakeRepo repo) {
  final c = ProviderContainer(overrides: [adminAuthRepositoryProvider.overrideWithValue(repo)]);
  addTearDown(c.dispose);
  return c;
}

Future<_FakeRepo> _pumpLogin(WidgetTester tester, {ApiException? failWith, String? challenge, ApiException? codeFailure}) async {
  final repo = _FakeRepo(failWith: failWith, challenge: challenge, codeFailure: codeFailure);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [adminAuthRepositoryProvider.overrideWithValue(repo)],
      child: const MaterialApp(home: AdminLoginScreen()),
    ),
  );
  return repo;
}

void main() {
  group('AdminLoginController', () {
    test('success leaves no error; failure exposes the ApiException', () async {
      final ok = _container(_FakeRepo());
      await ok.read(adminLoginControllerProvider.notifier).submit(email: 'a@x.in', password: 'pw');
      expect(ok.read(adminLoginControllerProvider).hasError, isFalse);

      final bad = _container(_FakeRepo(failWith: ApiException(401, 'INVALID_CREDENTIALS')));
      await bad.read(adminLoginControllerProvider.notifier).submit(email: 'a@x.in', password: 'pw');
      final error = bad.read(adminLoginControllerProvider).error;
      expect(error, isA<ApiException>().having((e) => e.code, 'code', 'INVALID_CREDENTIALS'));

      bad.read(adminLoginControllerProvider.notifier).clearError();
      expect(bad.read(adminLoginControllerProvider).hasError, isFalse);
    });
  });

  group('AdminLoginScreen', () {
    testWidgets('validates before calling the server', (tester) async {
      final repo = await _pumpLogin(tester);
      await tester.tap(find.text('Sign In'));
      await tester.pump();
      expect(find.text('Enter your email'), findsOneWidget);
      expect(find.text('Enter your password'), findsOneWidget);

      await tester.enterText(find.widgetWithText(TextFormField, 'Work email'), 'not-an-email');
      await tester.tap(find.text('Sign In'));
      await tester.pump();
      expect(find.text('Enter a valid email'), findsOneWidget);
      expect(repo.calls, isEmpty);
    });

    testWidgets('submits the entered credentials', (tester) async {
      final repo = await _pumpLogin(tester);
      await tester.enterText(find.widgetWithText(TextFormField, 'Work email'), ' asha@speedmoney.in ');
      await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'Sup3r-Secret-Pass');
      await tester.tap(find.text('Sign In'));
      await tester.pump();
      expect(repo.calls.single.password, 'Sup3r-Secret-Pass');
      expect(repo.calls.single.email.trim(), 'asha@speedmoney.in');
    });

    testWidgets('shows the generic credential error and clears it on edit', (tester) async {
      await _pumpLogin(tester, failWith: ApiException(401, 'INVALID_CREDENTIALS'));
      await tester.enterText(find.widgetWithText(TextFormField, 'Work email'), 'asha@speedmoney.in');
      await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'wrong');
      await tester.tap(find.text('Sign In'));
      await tester.pump();
      expect(find.textContaining('Incorrect email or password'), findsOneWidget);

      await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'wrong2');
      await tester.pump();
      expect(find.textContaining('Incorrect email or password'), findsNothing);
    });

    Future<void> signInWith(WidgetTester tester) async {
      await tester.enterText(find.widgetWithText(TextFormField, 'Work email'), 'asha@speedmoney.in');
      await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'Sup3r-Secret-Pass');
      await tester.tap(find.text('Sign In'));
      await tester.pump();
    }

    testWidgets('two-step sign-in asks for the code and sends it with the challenge', (tester) async {
      final repo = await _pumpLogin(tester, challenge: 'chal-1');
      await signInWith(tester);
      expect(find.text('Two-step Verification'), findsOneWidget);

      await tester.tap(find.text('Verify'));
      await tester.pump();
      expect(find.text('Enter the 6-digit code'), findsOneWidget);
      expect(repo.codes, isEmpty);

      await tester.enterText(find.widgetWithText(TextFormField, '6-digit code'), '123456');
      await tester.tap(find.text('Verify'));
      await tester.pump();
      expect(repo.codes, ['chal-1:123456']);
    });

    testWidgets('a wrong code keeps the second step; a recovery code can be used instead', (tester) async {
      final repo = await _pumpLogin(tester, challenge: 'chal-2', codeFailure: ApiException(401, 'INVALID_CODE'));
      await signInWith(tester);
      await tester.enterText(find.widgetWithText(TextFormField, '6-digit code'), '000000');
      await tester.tap(find.text('Verify'));
      await tester.pump();
      expect(find.textContaining('That code is not right'), findsOneWidget);
      expect(find.text('Two-step Verification'), findsOneWidget); // still on the second step

      await tester.tap(find.text('Use a recovery code'));
      await tester.pump();
      await tester.enterText(find.widgetWithText(TextFormField, 'Recovery code'), 'abcd-efgh-12');
      await tester.tap(find.text('Verify'));
      await tester.pump();
      expect(repo.codes.last, 'chal-2:rc=abcd-efgh-12');
    });

    testWidgets('an expired challenge sends the admin back to email and password', (tester) async {
      await _pumpLogin(tester, challenge: 'chal-3', codeFailure: ApiException(401, 'INVALID_CHALLENGE'));
      await signInWith(tester);
      await tester.enterText(find.widgetWithText(TextFormField, '6-digit code'), '123456');
      await tester.tap(find.text('Verify'));
      await tester.pump();
      expect(find.text('Admin Sign In'), findsOneWidget);
      expect(find.textContaining('expired'), findsOneWidget);
    });

    testWidgets('Back to sign in leaves the second step', (tester) async {
      await _pumpLogin(tester, challenge: 'chal-4');
      await signInWith(tester);
      await tester.tap(find.text('Back to sign in'));
      await tester.pump();
      expect(find.text('Admin Sign In'), findsOneWidget);
    });

    testWidgets('password is hidden until toggled', (tester) async {
      await _pumpLogin(tester);
      EditableText field() => tester.widget<EditableText>(
            find.descendant(of: find.widgetWithText(TextFormField, 'Password'), matching: find.byType(EditableText)),
          );
      expect(field().obscureText, isTrue);
      await tester.tap(find.byTooltip('Show password'));
      await tester.pump();
      expect(field().obscureText, isFalse);
    });
  });

  group('ApiClient', () {
    ApiClient client(http.Client c, {String? token}) =>
        ApiClient(baseUrl: 'http://x', tokenProvider: () async => token, client: c);

    test('maps a server error body to ApiException', () async {
      final api = client(MockClient((_) async => http.Response(jsonEncode({'error': {'code': 'INVALID_CREDENTIALS'}}), 401)));
      await expectLater(
        api.post('/api/admin/auth/login', body: {}, authenticated: false),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'INVALID_CREDENTIALS').having((e) => e.status, 'status', 401)),
      );
    });

    test('authenticated call without a token never hits the network', () async {
      var hit = false;
      final api = client(MockClient((_) async {
        hit = true;
        return http.Response('{}', 200);
      }));
      await expectLater(api.get('/api/admin/auth/me'), throwsA(isA<ApiException>().having((e) => e.isSessionEnded, 'ended', isTrue)));
      expect(hit, isFalse);
    });

    test('sends the bearer token and accepts an empty 204 body', () async {
      String? auth;
      final api = client(
        MockClient((r) async {
          auth = r.headers['Authorization'];
          return http.Response('', 204);
        }),
        token: 'T',
      );
      expect(await api.post('/api/admin/auth/logout'), isEmpty);
      expect(auth, 'Bearer T');
    });

    test('network failure becomes NETWORK', () async {
      final api = client(MockClient((_) async => throw http.ClientException('down')), token: 'T');
      await expectLater(api.get('/x'), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'NETWORK')));
    });
  });
}
