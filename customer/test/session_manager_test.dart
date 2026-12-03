import 'package:customer/core/state/app_state.dart';
import 'package:customer/features/security/data/biometric_service.dart';
import 'package:customer/features/security/presentation/biometric_provider.dart';
import 'package:customer/features/security/presentation/session_manager.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeUser implements User {
  @override
  String get uid => 'u1';
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

/// Like Android: the restored user is available synchronously through `currentUser`.
class _FakeAuth implements FirebaseAuth {
  _FakeAuth(this._user);
  final User? _user;
  @override
  User? get currentUser => _user;
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _FakeBio extends BiometricService {
  _FakeBio(this.delay);
  final Duration delay;
  @override
  Future<bool> get isAvailable async {
    await Future<void>.delayed(delay);
    return true;
  }

  @override
  Future<List<BiometricType>> get types async => const [];
}

/// Cold-starts the app with the given timings; returns whether the session ended up locked.
Future<bool> coldStart(
  WidgetTester tester, {
  required Duration authDelay,
  required Duration bioDelay,
  required bool signedIn,
  required bool lockEnabled,
}) async {
  SharedPreferences.setMockInitialValues({if (lockEnabled) 'biometric_lock_u1': true});
  final user = signedIn ? _FakeUser() : null;
  final container = ProviderContainer(overrides: [
    firebaseAuthProvider.overrideWithValue(_FakeAuth(user)),
    authStateProvider.overrideWith((ref) => Stream.fromFuture(Future<User?>.delayed(authDelay, () => user))),
    biometricServiceProvider.overrideWithValue(_FakeBio(bioDelay)),
  ]);
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: const MaterialApp(home: SessionManager(child: SizedBox())),
  ));
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
  return container.read(appSessionProvider).isLocked;
}

void main() {
  const fast = Duration.zero;
  const slow = Duration(milliseconds: 300);

  group('cold start with the screen lock turned on', () {
    testWidgets('the user is restored BEFORE the preference loads → locked', (tester) async {
      expect(await coldStart(tester, authDelay: fast, bioDelay: slow, signedIn: true, lockEnabled: true), isTrue);
    });

    // Regression: this ordering used to mark the check "done" before the user was known, so the lock was skipped.
    testWidgets('the preference loads BEFORE the user is restored → still locked', (tester) async {
      expect(await coldStart(tester, authDelay: slow, bioDelay: fast, signedIn: true, lockEnabled: true), isTrue);
    });

    testWidgets('both settle at the same moment → locked', (tester) async {
      expect(await coldStart(tester, authDelay: slow, bioDelay: slow, signedIn: true, lockEnabled: true), isTrue);
    });
  });

  group('cold start where no lock is needed', () {
    testWidgets('signed in but the lock is off → not locked', (tester) async {
      expect(await coldStart(tester, authDelay: slow, bioDelay: fast, signedIn: true, lockEnabled: false), isFalse);
    });

    testWidgets('nobody signed in (even with a stored lock preference) → not locked', (tester) async {
      expect(await coldStart(tester, authDelay: slow, bioDelay: fast, signedIn: false, lockEnabled: true), isFalse);
    });
  });
}
