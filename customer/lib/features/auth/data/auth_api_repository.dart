import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../../../core/network/api_client.dart';
import '../domain/auth_repository.dart';

/// `/api/auth/*` for sign-up and password reset, and Firebase email + password for sign-in.
class AuthApiRepository implements AuthRepository {
  AuthApiRepository(this._api, this._firebase);

  final ApiClient _api;
  final FirebaseAuth _firebase;

  /// Without a bound, an unreachable Firebase Auth host (e.g. a wrong emulator address) hangs forever.
  static const signInTimeout = Duration(seconds: 20);

  /// Firebase answers a wrong password and an unknown email the same way, on purpose; so do we.
  static const _badCredentials = {'invalid-credential', 'wrong-password', 'user-not-found', 'invalid-email', 'invalid-login-credentials'};

  @override
  Future<void> signInWithPassword(String email, String password) async {
    try {
      final cred = await _firebase.signInWithEmailAndPassword(email: email.trim(), password: password).timeout(signInTimeout);
      // Staff accounts share Firebase Auth with customers; only a customer may use this app.
      final role = (await cred.user?.getIdTokenResult())?.claims?['role'];
      if (role != 'customer') {
        await _firebase.signOut();
        throw ApiException(401, 'INVALID_CREDENTIALS');
      }
    } on TimeoutException {
      debugPrint('[SpeedMoney] signInWithEmailAndPassword timed out after $signInTimeout');
      throw ApiException(0, 'SIGN_IN_TIMEOUT');
    } on FirebaseAuthException catch (e) {
      debugPrint('[SpeedMoney] sign-in failed: code=${e.code} message=${e.message}');
      throw ApiException(
        e.code == 'network-request-failed' ? 0 : 401,
        switch (e.code) {
          _ when _badCredentials.contains(e.code) => 'INVALID_CREDENTIALS',
          'user-disabled' => 'ACCOUNT_DISABLED',
          'too-many-requests' => 'TOO_MANY_ATTEMPTS',
          'network-request-failed' => 'NETWORK',
          _ => 'SIGN_IN_FAILED',
        },
        {'detail': e.code},
      );
    }
  }

  @override
  Future<String> startPhoneOtp(String mobile, OtpPurpose purpose) async {
    final res = await _api.post('/api/auth/phone/start', body: {'phone': mobile, 'purpose': purpose.wire}, authenticated: false);
    return res['proofId'] as String;
  }

  @override
  Future<void> resendPhoneOtp(String proofId) =>
      _api.post('/api/auth/phone/resend', body: {'proofId': proofId}, authenticated: false);

  @override
  Future<String> verifyPhoneOtp(String proofId, String otp) async {
    final res = await _api.post('/api/auth/phone/verify', body: {'proofId': proofId, 'otp': otp}, authenticated: false);
    return res['phoneProof'] as String;
  }

  @override
  Future<String> startEmailOtp(String phoneProof, String email) async {
    final res = await _api.post('/api/auth/email/start', body: {'phoneProof': phoneProof, 'email': email}, authenticated: false);
    return res['proofId'] as String;
  }

  @override
  Future<void> resendEmailOtp(String proofId) =>
      _api.post('/api/auth/email/resend', body: {'proofId': proofId}, authenticated: false);

  @override
  Future<String> verifyEmailOtp(String proofId, String otp) async {
    final res = await _api.post('/api/auth/email/verify', body: {'proofId': proofId, 'otp': otp}, authenticated: false);
    return res['emailProof'] as String;
  }

  @override
  Future<void> register({required String phoneProof, required String emailProof, required String password}) async {
    final res = await _api.post(
      '/api/auth/register',
      body: {'phoneProof': phoneProof, 'emailProof': emailProof, 'password': password},
      authenticated: false,
    );
    await _signInWithToken(res['customToken'] as String);
  }

  @override
  Future<String> resetPassword({required String phoneProof, required String newPassword}) async {
    final res = await _api.post(
      '/api/auth/password/reset',
      body: {'phoneProof': phoneProof, 'newPassword': newPassword},
      authenticated: false,
    );
    return res['email'] as String;
  }

  @override
  Future<void> signInWithResetProof(String phoneProof) async {
    final res = await _api.post('/api/auth/login/otp', body: {'phoneProof': phoneProof}, authenticated: false);
    await _signInWithToken(res['customToken'] as String);
  }

  /// Signs in with the token the server minted for the account it just created (valid ~1 hour).
  Future<void> _signInWithToken(String customToken) async {
    try {
      await _firebase.signInWithCustomToken(customToken).timeout(signInTimeout);
    } on TimeoutException {
      debugPrint('[SpeedMoney] signInWithCustomToken timed out after $signInTimeout');
      throw ApiException(0, 'SIGN_IN_TIMEOUT');
    } on FirebaseAuthException catch (e) {
      debugPrint('[SpeedMoney] signInWithCustomToken failed: code=${e.code} message=${e.message}');
      throw ApiException(0, 'SIGN_IN_FAILED', {'detail': e.code});
    } on Exception catch (e) {
      // Anything else (platform channel, network stack…) must also surface as a sign-in failure, not hang the UI.
      debugPrint('[SpeedMoney] signInWithCustomToken failed: ${e.runtimeType}: $e');
      throw ApiException(0, 'SIGN_IN_FAILED', {'detail': e.runtimeType.toString()});
    }
  }
}
