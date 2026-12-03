import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import '../state/app_state.dart';

/// Server error: `{ "error": { "code": "...", ...extra } }`. [status] 0 = no response (network/timeout).
class ApiException implements Exception {
  ApiException(this.status, this.code, [this.extra = const {}]);

  final int status;
  final String code;
  final Map<String, dynamic> extra;

  bool get isUnauthenticated => status == 401;

  /// Copy the UI can show as-is. The server only returns codes, never display text.
  String get message => _messages[code] ?? 'Something went wrong. Please try again.';

  @override
  String toString() => 'ApiException($status, $code)';

  static const _messages = {
    'NETWORK': 'Cannot reach SpeedMoney. Check your connection and try again.',
    'UNAUTHENTICATED': 'Your session has expired. Please sign in again.',
    'SESSION_EXPIRED': 'Your session has expired. Please sign in again.',
    'INVALID_CREDENTIALS': 'Email or password is incorrect.',
    'ACCOUNT_LOCKED': 'Too many failed attempts. Try again later.',
    'RATE_LIMITED': 'Too many attempts. Please wait a few minutes.',
    'VALIDATION_ERROR': 'Please check the details you entered.',
    'NOT_FOUND': 'We could not find that loan. It may no longer be assigned to you.',
    'LOAN_NOT_ACTIVE': 'This loan is not active.',
    'OVERPAYMENT': 'That is more than the customer owes.',
    'NOTHING_TO_CARRY': 'Nothing can move to the next EMI (this is the last EMI or nothing is left on it). Collect the full amount.',
    'IDEMPOTENCY_KEY_REUSED': 'Something changed while sending. Please start again.',
    'INVALID_PROMISE_DATE': 'A promise must fall within the next 30 days.',
    'INVALID_FOLLOW_UP': 'Follow up within the next 60 days.',
    'EXCEEDS_CASH_IN_HAND': 'That is more than the cash you are holding.',
    'CONDUCT_VERSION_MISMATCH': 'The guidelines changed. Reload and read the latest version.',
    'PAYMENT_FAILED': 'The payment did not go through. Tap Open payment again to retry.',
    'PAYMENT_PROVIDER_UNAVAILABLE': 'Online payment is temporarily unavailable.',
    'PAYMENT_PROVIDER_ERROR': 'Online payment is temporarily unavailable.',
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
  }) : _http = client ?? http.Client();

  final String baseUrl;
  final Future<String?> Function() tokenProvider;
  final Duration timeout;
  final http.Client _http;

  /// Called when the server answers 401 to an *authenticated* call, so the app can sign out once.
  final void Function()? onUnauthenticated;

  Future<Map<String, dynamic>> get(String path) => _send('GET', path);

  Future<Map<String, dynamic>> post(String path, {Map<String, dynamic>? body, bool authenticated = true, String? idempotencyKey}) =>
      _send('POST', path, body: body ?? const {}, authenticated: authenticated, idempotencyKey: idempotencyKey);

  Future<Map<String, dynamic>> delete(String path, {Map<String, dynamic>? body}) => _send('DELETE', path, body: body);

  /// Fresh key per user action; reuse the same one when retrying that action.
  static String newIdempotencyKey() {
    final r = Random.secure();
    return List.generate(32, (_) => r.nextInt(16).toRadixString(16)).join();
  }

  Future<Map<String, dynamic>> _send(String method, String path, {Map<String, dynamic>? body, bool authenticated = true, String? idempotencyKey}) async {
    final headers = <String, String>{
      'Accept': 'application/json',
      if (body != null) 'Content-Type': 'application/json',
      'Idempotency-Key': ?idempotencyKey,
    };
    if (authenticated) {
      final token = await tokenProvider();
      if (token == null) throw ApiException(401, 'UNAUTHENTICATED');
      headers['Authorization'] = 'Bearer $token';
    }

    final uri = Uri.parse('$baseUrl$path');
    final http.Response res;
    try {
      final req = switch (method) {
        'GET' => _http.get(uri, headers: headers),
        'DELETE' => _http.delete(uri, headers: headers, body: body == null ? null : jsonEncode(body)),
        _ => _http.post(uri, headers: headers, body: jsonEncode(body)),
      };
      res = await req.timeout(timeout);
    } on TimeoutException {
      throw ApiException(0, 'NETWORK');
    } on http.ClientException {
      throw ApiException(0, 'NETWORK');
    }

    final json = _decode(res.body);
    if (res.statusCode >= 200 && res.statusCode < 300) return json;
    if (res.statusCode == 401 && authenticated) onUnauthenticated?.call();
    final err = (json['error'] as Map?)?.cast<String, dynamic>() ?? const {};
    throw ApiException(res.statusCode, err['code'] as String? ?? 'INTERNAL', Map.of(err)..remove('code'));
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
  final firebaseAuth = ref.watch(firebaseAuthProvider);
  var signingOut = false; // several requests can fail with 401 together: sign out once
  return ApiClient(
    client: ref.watch(httpClientProvider),
    baseUrl: AppConfig.backendApiUrl,
    tokenProvider: () async => firebaseAuth.currentUser?.getIdToken(),
    onUnauthenticated: () {
      if (signingOut) return;
      signingOut = true;
      ref.read(appSessionProvider.notifier).signOut().whenComplete(() => signingOut = false);
    },
  );
});
