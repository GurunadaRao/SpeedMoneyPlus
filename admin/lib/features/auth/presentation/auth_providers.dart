import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/state/app_state.dart';
import '../../push/presentation/push_coordinator.dart';
import '../data/admin_auth_api_repository.dart';
import '../domain/admin_auth_repository.dart';

/// The only place the concrete repository is chosen; override in tests with a fake.
final adminAuthRepositoryProvider = Provider<AdminAuthRepository>(
  (ref) => AdminAuthApiRepository(ref.watch(apiClientProvider), ref.watch(firebaseAuthProvider)),
);

/// Sign-in form state: idle (`data(null)`), waiting for the second step (`data(challengeToken)`), in flight
/// (`loading`) or failed (`error` = [ApiException]). Success needs no state of its own: Firebase's auth stream flips
/// and the router redirects.
class AdminLoginController extends Notifier<AsyncValue<String?>> {
  @override
  AsyncValue<String?> build() => const AsyncData(null);

  /// The challenge being answered, kept through a failed code so the admin can simply retype it.
  String? _challenge;

  Future<void> submit({required String email, required String password}) async {
    if (state.isLoading) return;
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      _challenge = await ref.read(adminAuthRepositoryProvider).signIn(email: email, password: password);
      return _challenge;
    });
  }

  Future<void> verifyTwoFactor({String? code, String? recoveryCode}) async {
    final challenge = _challenge;
    if (state.isLoading || challenge == null) return;
    state = const AsyncLoading();
    try {
      await ref.read(adminAuthRepositoryProvider).completeTwoFactor(challengeToken: challenge, code: code, recoveryCode: recoveryCode);
      _challenge = null;
      state = const AsyncData(null);
    } catch (e, st) {
      // An expired or used-up challenge can't be retried: back to email + password.
      if (e is ApiException && e.code == 'INVALID_CHALLENGE') _challenge = null;
      state = AsyncError(e, st);
    }
  }

  /// Leave the second step and start again.
  void cancelTwoFactor() {
    _challenge = null;
    state = const AsyncData(null);
  }

  /// Whether the form shows the second step (also while a code is being checked or after a wrong one).
  bool get awaitingSecondStep => _challenge != null;

  void clearError() {
    if (state.hasError) state = AsyncData(_challenge);
  }
}

final adminLoginControllerProvider =
    NotifierProvider<AdminLoginController, AsyncValue<String?>>(AdminLoginController.new);

/// The signed-in admin, re-validated by the server whenever the Firebase user changes. If the server
/// ends the session (logged out elsewhere, suspended, expired) the app signs out locally too.
final adminProfileProvider = FutureProvider.autoDispose<AdminProfile>(
  (ref) async {
    ref.watch(authStateProvider.select((a) => a.value?.uid));
    try {
      return await ref.read(adminAuthRepositoryProvider).currentProfile();
    } on ApiException catch (e) {
      if (e.isSessionEnded) await ref.read(appSessionProvider.notifier).signOut();
      rethrow;
    }
  },
  retry: (_, _) => null, // a rejected session must not be retried in a loop
);

/// Signs out on the server (best effort) and then locally, which sends the router back to the login screen.
final adminSignOutProvider = Provider<Future<void> Function()>((ref) {
  return () async {
    // Drop the push token first: revoking the session would make that request unauthenticated.
    await ref.read(pushCoordinatorProvider).unregister();
    try {
      await ref.read(adminAuthRepositoryProvider).revokeSession();
    } on ApiException {
      // Offline or already revoked: local sign-out below still ends this device's session.
    }
    await ref.read(appSessionProvider.notifier).signOut();
  };
});
