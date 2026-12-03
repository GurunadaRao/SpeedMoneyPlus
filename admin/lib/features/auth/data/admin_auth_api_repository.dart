import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';

import '../../../core/network/api_client.dart';
import '../domain/admin_auth_repository.dart';

/// Talks to `/api/admin/auth/*` and carries the resulting custom token into Firebase Auth.
class AdminAuthApiRepository implements AdminAuthRepository {
  AdminAuthApiRepository(this._api, this._firebase);

  final ApiClient _api;
  final FirebaseAuth _firebase;

  /// Without a bound, an unreachable Firebase Auth host (e.g. a wrong emulator address) hangs forever.
  static const signInTimeout = Duration(seconds: 20);

  @override
  Future<String?> signIn({required String email, required String password}) async {
    final res = await _api.post(
      '/api/admin/auth/login',
      body: {'email': email.trim(), 'password': password},
      authenticated: false,
    );
    if (res['twoFactorRequired'] == true) return res['challengeToken'] as String;
    await _firebaseSignIn(res['customToken'] as String);
    return null;
  }

  @override
  Future<void> completeTwoFactor({required String challengeToken, String? code, String? recoveryCode}) async {
    final res = await _api.post(
      '/api/admin/auth/2fa/verify',
      body: {'challengeToken': challengeToken, 'code': ?code, 'recoveryCode': ?recoveryCode},
      authenticated: false,
    );
    await _firebaseSignIn(res['customToken'] as String);
  }

  Future<void> _firebaseSignIn(String customToken) async {
    try {
      await _firebase.signInWithCustomToken(customToken).timeout(signInTimeout);
    } on TimeoutException {
      throw ApiException(0, 'SIGN_IN_TIMEOUT');
    } on FirebaseAuthException catch (e) {
      throw ApiException(0, 'SIGN_IN_FAILED', {'detail': e.code});
    }
  }

  @override
  Future<AdminProfile> currentProfile() async {
    final res = await _api.get('/api/admin/auth/me');
    return AdminProfile.fromJson((res['admin'] as Map).cast<String, dynamic>());
  }

  @override
  Future<void> revokeSession() => _api.post('/api/admin/auth/logout');
}
