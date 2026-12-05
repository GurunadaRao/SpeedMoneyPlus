import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import '../state/app_state.dart';
import '../widgets/app_toast.dart';

/// Server error: `{ "error": { "code": "...", ...extra } }`. [status] 0 = no response (network/timeout).
class ApiException implements Exception {
  ApiException(this.status, this.code, [this.extra = const {}]);

  final int status;
  final String code;
  final Map<String, dynamic> extra;

  int? get retryAfterSec => (extra['retryAfterSec'] as num?)?.toInt();
  bool get isUnauthenticated => status == 401;

  /// Copy the UI can show as-is. The server only returns codes, never display text.
  /// Sign-in failures append the Firebase error code so a tester can see the real cause.
  String get message {
    final base = _messages[code] ?? 'Something went wrong. Please try again.';
    final detail = extra['detail'];
    if (code == 'WEAK_PASSWORD') {
      final missing = (extra['missing'] as List?)?.cast<String>() ?? const [];
      return missing.isEmpty ? base : 'Password needs ${missing.join(', ')}.';
    }
    return code == 'SIGN_IN_FAILED' && detail != null ? '$base ($detail)' : base;
  }

  @override
  String toString() => 'ApiException($status, $code)';

  static const _messages = {
    'NETWORK': 'Cannot reach SpeedMoney. Check your connection and try again.',
    'OTP_INVALID': 'Incorrect code. Please try again.',
    'OTP_COOLDOWN': 'Please wait a moment before requesting another code.',
    'OTP_HOURLY_LIMIT': 'Too many codes requested. Please try again later.',
    'OTP_ATTEMPTS_EXCEEDED': 'Too many incorrect attempts. Request a new code.',
    'OTP_SEND_FAILED': 'We could not send the code. Please try again.',
    'OTP_RESEND_FAILED': 'We could not resend the code. Please try again.',
    'OTP_PROVIDER_UNAVAILABLE': 'Code delivery is temporarily unavailable. Please try again.',
    'INVALID_PROOF': 'Verification expired. Please request a new code.',
    'PHONE_IN_USE': 'This mobile number is already registered. Please sign in instead.',
    'USER_NOT_FOUND': 'No account found for this mobile number.',
    'INVALID_CREDENTIALS': 'Invalid email or password. Please try again.',
    'ACCOUNT_DISABLED': 'This account has been suspended. Please contact customer support.',
    'TOO_MANY_ATTEMPTS': 'Too many attempts. Please wait a few minutes or reset your password.',
    'WEAK_PASSWORD': 'Choose a stronger password.',
    'EMAIL_IN_USE': 'This email is already registered.',
    'VALIDATION_ERROR': 'Please check the details you entered.',
    'RATE_LIMITED': 'Too many attempts. Please wait a few minutes.',
    'ONBOARDING_OUT_OF_ORDER': 'Let’s pick up where you left off.',
    'ONBOARDING_NOT_FOUND': 'We could not find your sign-up. Please sign in again.',
    'UNAUTHENTICATED': 'Your session has expired. Please sign in again.',
    'SIGN_IN_FAILED': 'Your number is verified, but we could not finish signing you in. Tap Verify to try again.',
    'SIGN_IN_TIMEOUT': 'Your number is verified, but sign-in is taking too long. Check your connection and tap Verify to try again.',
    'NOT_FOUND': 'We could not find that. Please refresh and try again.',
    // Loans: applying
    'PRODUCT_NOT_AVAILABLE': 'This loan product is no longer available.',
    'AMOUNT_OUT_OF_RANGE': 'Choose an amount within the range this product offers.',
    'AMOUNT_NOT_ON_STEP': 'Choose one of the amounts this product offers.',
    'TENURE_NOT_OFFERED': 'Choose one of the tenures this product offers.',
    'FREQUENCY_NOT_OFFERED': 'Choose one of the repayment options this product offers.',
    'CHARGES_TOO_HIGH': 'This amount is too small for this product. Try a higher amount.',
    'ONBOARDING_INCOMPLETE': 'Finish setting up your account before applying.',
    'ACCOUNT_NOT_ELIGIBLE': 'Your account cannot apply for a loan right now. Please contact support.',
    'AGE_NOT_ELIGIBLE': 'Applicants must be between 21 and 80 years old.',
    'ACTIVE_LOAN_EXISTS': 'You already have a loan in progress. You can apply again once it is closed.',
    'REAPPLY_COOLDOWN': 'You can apply again after the waiting period following your last application.',
    'REAPPLY_LIMIT': 'You cannot apply right now. Please contact support.',
    'INCOME_TOO_LOW': 'Your monthly income is below the minimum for this loan.',
    'INVALID_NOMINEE_PHONE': 'The nominee needs a phone number different from yours and your referrer’s.',
    'IDEMPOTENCY_KEY_REUSED': 'Something changed while sending. Please try again.',
    // Loans: referral
    'INVALID_REFERRAL_PHONE': 'Use a referrer number that is not yours or your nominee’s.',
    'REFERRAL_LIMIT': 'Too many referral attempts today. Please try again tomorrow.',
    'REFERRAL_RESEND_LIMIT': 'No more codes can be sent to this number. Start again.',
    'REFERRAL_ALREADY_USED': 'This referral has already been used.',
    'REFERRAL_NOT_PENDING': 'This referral code has expired. Start again.',
    'REFERRAL_NOT_VERIFIED': 'Verify your referrer’s number, or remove it.',
    // Loans: documents and corrections
    'NOT_ACCEPTING_DOCUMENTS': 'Documents can no longer be changed for this application.',
    'ALREADY_SUBMITTED': 'This has already been submitted.',
    'ASSET_DOC_REQUIRED': 'An asset document is required for this amount.',
    'ASSET_NOT_REQUIRED': 'An asset document is not needed for this application.',
    'UNSUPPORTED_FILE_TYPE': 'Use a JPG or PNG photo (or a PDF where allowed).',
    'FILE_TOO_LARGE': 'That file is larger than 5 MB. Choose a smaller one.',
    'FILE_NOT_UPLOADED': 'A document did not finish uploading. Please upload it again.',
    'INVALID_FILE_REF': 'A document did not finish uploading. Please upload it again.',
    'DUPLICATE_DOCUMENT': 'Each document needs its own photo. The same image was used twice.',
    'SAME_DOCUMENT': 'That is the same file as before. Please upload a new one.',
    'VERSION_CONFLICT': 'Your application was just updated. We’ve refreshed it — please check and try again.',
    'FIELD_NOT_RETURNED': 'That item does not need correcting.',
    'LOAN_CLOSED_FOR_CHANGES': 'This application can no longer be changed.',
    // Loans: bank and agreement
    'NOT_AT_BANK_STAGE': 'Bank details can be added once your loan is approved.',
    'USE_RESUBMIT': 'Please correct your bank details from the corrections screen.',
    'KFS_NOT_READY': 'Your sanction letter is not ready yet.',
    'KFS_CHANGED': 'Your loan details changed. Please review the sanction letter again.',
    'ALREADY_SIGNED': 'You have already signed this sanction letter.',
    // Loans: payments
    'LOAN_NOT_ACTIVE': 'Payments open once your loan is paid out.',
    'OVERPAYMENT': 'That is more than you owe.',
    'PAYMENT_FAILED': 'The payment did not go through. If money was deducted it will be returned by your bank, or shows here shortly.',
    'INVALID_SIGNATURE': 'We could not confirm that payment. If money was deducted it will show here shortly.',
    'PAYMENT_PROVIDER_UNAVAILABLE': 'Online payment is temporarily unavailable. Please try again shortly.',
    'PAYMENT_PROVIDER_ERROR': 'Online payment is temporarily unavailable. Please try again shortly.',
    // Help, privacy and settings
    'GRIEVANCE_CLOSED': 'This complaint is closed. You can raise a new one.',
    'TOO_MANY_OPEN_GRIEVANCES': 'You already have several open complaints. Please wait for them to be resolved.',
    'NOT_RESOLVED': 'You can rate a complaint once it is resolved.',
    'REQUEST_ALREADY_PENDING': 'You already have this request in progress.',
    // Profile edit access
    'PENDING_REQUEST_EXISTS': 'You already have an edit request waiting for review.',
    'REQUEST_COOLDOWN': 'Your last request was declined recently. Please try again in a few days.',
    'REASON_TOO_SHORT': 'Please give a short reason (at least 10 characters).',
  };
}

/// Thin JSON-over-HTTP client for the SpeedMoney server. Attaches the Firebase ID token.
class ApiClient {
  ApiClient({
    required this.baseUrl,
    required this.tokenProvider,
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
    this.onUnauthenticated,
    this.tokenRefresher,
  }) : _http = client ?? http.Client();

  final String baseUrl;
  final Future<String?> Function() tokenProvider;

  /// Returns a freshly minted token (or null if the session cannot be refreshed). On a 401 the call is retried ONCE
  /// with it before the session is declared dead: a token that merely went stale (clock skew, a rotated key, a
  /// claim that changed) must not sign a customer out right after they verified their code.
  final Future<String?> Function()? tokenRefresher;
  final Duration timeout;
  final http.Client _http;

  /// Called when the server answers 401 to an *authenticated* call: it no longer accepts this session (revoked,
  /// disabled, expired beyond refresh). The app uses it to sign out instead of failing every screen separately.
  /// Public calls (OTP start/verify) never trigger it.
  final void Function()? onUnauthenticated;

  Future<Map<String, dynamic>> get(String path, {bool authenticated = true}) => _send('GET', path, authenticated: authenticated);

  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic>? body,
    bool authenticated = true,
    String? idempotencyKey,
  }) =>
      _send('POST', path, body: body ?? const {}, authenticated: authenticated, idempotencyKey: idempotencyKey);

  Future<Map<String, dynamic>> patch(
    String path, {
    Map<String, dynamic>? body,
    bool authenticated = true,
    String? idempotencyKey,
  }) =>
      _send('PATCH', path, body: body ?? const {}, authenticated: authenticated, idempotencyKey: idempotencyKey);

  Future<Map<String, dynamic>> put(
    String path, {
    Map<String, dynamic>? body,
    bool authenticated = true,
    String? idempotencyKey,
  }) =>
      _send('PUT', path, body: body ?? const {}, authenticated: authenticated, idempotencyKey: idempotencyKey);

  Future<Map<String, dynamic>> delete(String path, {Map<String, dynamic>? body}) => _send('DELETE', path, body: body);

  /// Fresh key per user action; reuse the same one when retrying that action.
  static String newIdempotencyKey() {
    final r = Random.secure();
    return List.generate(32, (_) => r.nextInt(16).toRadixString(16)).join();
  }

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Map<String, dynamic>? body,
    bool authenticated = true,
    String? idempotencyKey,
  }) async {
    var token = authenticated ? await tokenProvider() : null;
    if (authenticated && token == null) throw ApiException(401, 'UNAUTHENTICATED');

    var res = await _request(method, path, body: body, token: token, idempotencyKey: idempotencyKey);
    if (res.statusCode == 401 && authenticated && tokenRefresher != null) {
      final fresh = await tokenRefresher!();
      if (fresh != null && fresh != token) {
        token = fresh;
        // Same Idempotency-Key: a state-changing call that did land is replayed by the server, not repeated.
        res = await _request(method, path, body: body, token: token, idempotencyKey: idempotencyKey);
      }
    }

    final json = _decode(res.body);
    if (res.statusCode >= 200 && res.statusCode < 300) return json;
    if (res.statusCode == 401 && authenticated) onUnauthenticated?.call();
    final err = (json['error'] as Map?)?.cast<String, dynamic>() ?? const {};
    throw ApiException(
      res.statusCode,
      err['code'] as String? ?? 'INTERNAL',
      Map.of(err)..remove('code'),
    );
  }

  Future<http.Response> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    String? token,
    String? idempotencyKey,
  }) async {
    final headers = <String, String>{
      'Accept': 'application/json',
      if (body != null) 'Content-Type': 'application/json',
      'Idempotency-Key': ?idempotencyKey,
      'Authorization': ?(token == null ? null : 'Bearer $token'),
    };
    final uri = Uri.parse('$baseUrl$path');
    try {
      final req = switch (method) {
        'GET' => _http.get(uri, headers: headers),
        'PATCH' => _http.patch(uri, headers: headers, body: jsonEncode(body)),
        'PUT' => _http.put(uri, headers: headers, body: jsonEncode(body)),
        'DELETE' => _http.delete(uri, headers: headers, body: body == null ? null : jsonEncode(body)),
        _ => _http.post(uri, headers: headers, body: jsonEncode(body)),
      };
      return await req.timeout(timeout);
    } on TimeoutException {
      throw ApiException(0, 'NETWORK');
    } on http.ClientException {
      throw ApiException(0, 'NETWORK');
    }
  }

  Map<String, dynamic> _decode(String raw) {
    try {
      final v = jsonDecode(raw);
      return v is Map<String, dynamic> ? v : const {};
    } catch (_) {
      return const {};
    }
  }
}

/// The underlying HTTP client, injectable so tests can answer requests without a network.
final httpClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

final apiClientProvider = Provider<ApiClient>((ref) {
  final firebaseAuth = ref.watch(firebaseAuthProvider); // injected, so tests/overrides can swap it
  var signingOut = false; // several requests can fail with 401 together: sign out and tell the user once
  return ApiClient(
    client: ref.watch(httpClientProvider),
    baseUrl: AppConfig.backendOrigin,
    tokenProvider: () async => firebaseAuth.currentUser?.getIdToken(),
    tokenRefresher: () async {
      try {
        return await firebaseAuth.currentUser?.getIdToken(true);
      } catch (_) {
        return null; // refresh refused (revoked / disabled / offline): the 401 stands
      }
    },
    onUnauthenticated: () {
      if (signingOut) return;
      signingOut = true;
      AppToast.error(ApiException(401, 'UNAUTHENTICATED').message);
      ref.read(appSessionProvider.notifier).signOut().whenComplete(() => signingOut = false);
    },
  );
});
