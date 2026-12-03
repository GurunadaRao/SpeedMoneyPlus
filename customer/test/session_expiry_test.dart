import 'dart:convert';

import 'package:customer/core/network/api_client.dart';
import 'package:customer/core/state/app_state.dart';
import 'package:customer/features/profile/data/profile_repository.dart';
import 'package:customer/features/profile/presentation/screens/profile_screen.dart';
import 'package:customer/features/security/presentation/biometric_provider.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

class _FakeUser implements User {
  @override
  String get uid => 'u1';
  @override
  Future<String> getIdToken([bool forceRefresh = false]) async => 'tok';
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _FakeAuth implements FirebaseAuth {
  int signOutCalls = 0;
  @override
  User? get currentUser => _FakeUser();
  @override
  Future<void> signOut() async => signOutCalls++;
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

http.Response _json(int status, Map<String, dynamic> body) => http.Response(jsonEncode(body), status);

/// Screen lock "on" without touching platform channels.
class _LockOn extends BiometricNotifier {
  @override
  BiometricState build() => const BiometricState(loaded: true, available: true, enabled: true);
}

class _LockOff extends BiometricNotifier {
  @override
  BiometricState build() => const BiometricState(loaded: true);
}

class _SpyLockOn extends BiometricNotifier {
  _SpyLockOn({required this.allowAuth});
  final bool allowAuth;
  final List<String> authReasons = [];

  @override
  BiometricState build() => const BiometricState(loaded: true, available: true, enabled: true);

  @override
  Future<bool> authenticate(String reason) async {
    authReasons.add(reason);
    return allowAuth;
  }

  @override
  Future<void> setEnabled(bool value) async {
    state = state.copyWith(enabled: value);
  }
}

void main() {
  group('ApiClient.onUnauthenticated', () {
    ApiClient client(MockClientHandler handler, void Function() onUnauth) => ApiClient(
          baseUrl: 'http://test',
          tokenProvider: () async => 'tok',
          client: MockClient(handler),
          onUnauthenticated: onUnauth,
        );

    test('fires on a 401 to an authenticated call', () async {
      var fired = 0;
      final c = client((_) async => _json(401, {'error': {'code': 'UNAUTHENTICATED'}}), () => fired++);
      await expectLater(c.get('/api/profile'), throwsA(isA<ApiException>().having((e) => e.status, 'status', 401)));
      expect(fired, 1);
    });

    test('does NOT fire for public calls (wrong OTP is not a lost session), other errors, or success', () async {
      var fired = 0;
      final c401 = client((_) async => _json(401, {'error': {'code': 'UNAUTHENTICATED'}}), () => fired++);
      await expectLater(c401.post('/api/auth/phone/verify', authenticated: false), throwsA(isA<ApiException>()));
      expect(fired, 0);

      final c403 = client((_) async => _json(403, {'error': {'code': 'FORBIDDEN'}}), () => fired++);
      await expectLater(c403.get('/x'), throwsA(isA<ApiException>()));
      final c500 = client((_) async => _json(500, {'error': {'code': 'INTERNAL'}}), () => fired++);
      await expectLater(c500.get('/x'), throwsA(isA<ApiException>()));
      final ok = client((_) async => _json(200, {'ok': true}), () => fired++);
      await ok.get('/x');
      expect(fired, 0);
    });
  });

  group('apiClientProvider: a rejected session signs the user out', () {
    test('three simultaneous 401s sign out ONCE, and a later 401 can sign out again', () async {
      final auth = _FakeAuth();
      final container = ProviderContainer(overrides: [
        firebaseAuthProvider.overrideWithValue(auth),
        httpClientProvider.overrideWithValue(MockClient((_) async => _json(401, {'error': {'code': 'UNAUTHENTICATED'}}))),
      ]);
      addTearDown(container.dispose);
      final api = container.read(apiClientProvider);

      await Future.wait([
        for (var i = 0; i < 3; i++) api.get('/api/profile').then<void>((_) {}, onError: (_) {}),
      ]);
      await Future<void>.delayed(Duration.zero); // let signOut().whenComplete run
      expect(auth.signOutCalls, 1, reason: 'concurrent 401s must not sign out (or toast) three times');

      await api.get('/api/profile').then<void>((_) {}, onError: (_) {});
      await Future<void>.delayed(Duration.zero);
      expect(auth.signOutCalls, 2);
    });

    test('a signed-in user with a healthy session is left alone', () async {
      final auth = _FakeAuth();
      final container = ProviderContainer(overrides: [
        firebaseAuthProvider.overrideWithValue(auth),
        httpClientProvider.overrideWithValue(MockClient((_) async => _json(200, {'profile': {}}))),
      ]);
      addTearDown(container.dispose);
      await container.read(apiClientProvider).get('/api/profile');
      expect(auth.signOutCalls, 0);
    });
  });

  group('ProfileScreen', () {
    Future<(_FakeAuth, ProviderContainer)> pump(WidgetTester tester, {required bool lockOn}) async {
      final auth = _FakeAuth();
      final container = ProviderContainer(overrides: [
        firebaseAuthProvider.overrideWithValue(auth),
        profileProvider.overrideWith(
          (ref) async => const ProfileSummary(firstName: 'Asha', lastName: 'Rao', phone: '+916300614592', email: 'asha@example.com', locked: true),
        ),
        profileEditRequestProvider.overrideWith((ref) async => const ProfileEditRequestSummary()),
        biometricProvider.overrideWith(lockOn ? _LockOn.new : _LockOff.new),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: ProfileScreen())),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      return (auth, container);
    }

    testWidgets('shows who is signed in', (tester) async {
      await pump(tester, lockOn: false);
      expect(find.text('Asha Rao'), findsOneWidget);
      expect(find.text('PAN Number'), findsNothing);
      expect(find.text('Aadhaar Number'), findsNothing);
      expect(find.text('Referral rewards'), findsNothing);
      expect(find.text('Help & privacy'), findsNothing);
      expect(find.text('+916300614592'), findsAtLeastNWidgets(1));
      expect(find.text('asha@example.com'), findsOneWidget);
    });

    testWidgets('Sign out asks first; Cancel keeps the session', (tester) async {
      final (auth, _) = await pump(tester, lockOn: false);
      await tester.ensureVisible(find.text('Log Out'));
      await tester.tap(find.text('Log Out'));
      await tester.pumpAndSettle();
      expect(find.text('Sign out?'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(auth.signOutCalls, 0);
    });

    testWidgets('confirming Sign out signs out exactly once', (tester) async {
      final (auth, _) = await pump(tester, lockOn: false);
      await tester.ensureVisible(find.text('Log Out'));
      await tester.tap(find.text('Log Out'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Sign out')));
      await tester.pumpAndSettle();
      expect(auth.signOutCalls, 1);
    });

    testWidgets('"Lock app" appears only when the screen lock is on, and locks the session', (tester) async {
      await pump(tester, lockOn: false);
      expect(find.text('Lock App Now'), findsNothing);

      final (_, container) = await pump(tester, lockOn: true);
      await tester.ensureVisible(find.text('Lock App Now'));
      expect(find.text('Lock App Now'), findsOneWidget);
      await tester.tap(find.text('Lock App Now'));
      await tester.pump();
      expect(container.read(appSessionProvider).isLocked, isTrue);
    });

    testWidgets('disabling Screen Lock requires biometric verification', (tester) async {
      final spyFail = _SpyLockOn(allowAuth: false);
      await tester.pumpWidget(ProviderScope(
        key: UniqueKey(),
        overrides: [
          firebaseAuthProvider.overrideWithValue(_FakeAuth()),
          profileProvider.overrideWith(
            (_) async => const ProfileSummary(firstName: 'Asha', lastName: 'Rao', phone: '+916300614592', email: 'asha@example.com', locked: true),
          ),
          profileEditRequestProvider.overrideWith((_) async => const ProfileEditRequestSummary()),
          biometricProvider.overrideWith(() => spyFail),
        ],
        child: const MaterialApp(home: Scaffold(body: ProfileScreen())),
      ));
      await tester.pumpAndSettle();

      final sw = find.byType(Switch);
      await tester.ensureVisible(sw);
      await tester.tap(sw);
      await tester.pumpAndSettle();
      expect(spyFail.authReasons, ['Disable Screen Lock lock for SpeedMoney']);
      expect(tester.widget<Switch>(sw).value, isTrue);

      final spyOk = _SpyLockOn(allowAuth: true);
      await tester.pumpWidget(ProviderScope(
        key: UniqueKey(),
        overrides: [
          firebaseAuthProvider.overrideWithValue(_FakeAuth()),
          profileProvider.overrideWith(
            (_) async => const ProfileSummary(firstName: 'Asha', lastName: 'Rao', phone: '+916300614592', email: 'asha@example.com', locked: true),
          ),
          profileEditRequestProvider.overrideWith((_) async => const ProfileEditRequestSummary()),
          biometricProvider.overrideWith(() => spyOk),
        ],
        child: const MaterialApp(home: Scaffold(body: ProfileScreen())),
      ));
      await tester.pumpAndSettle();

      await tester.ensureVisible(sw);
      await tester.tap(sw);
      await tester.pumpAndSettle();
      expect(spyOk.authReasons, ['Disable Screen Lock lock for SpeedMoney']);
      expect(tester.widget<Switch>(sw).value, isFalse);
    });
  });
}
