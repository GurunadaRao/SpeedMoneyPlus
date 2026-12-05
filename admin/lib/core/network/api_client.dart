import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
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

  /// The token is missing, revoked or expired, or the admin was suspended: the session is over.
  bool get isSessionEnded => status == 401 || code == 'FORBIDDEN';

  /// Copy the UI can show as-is. The server only returns codes, never display text.
  /// One generic message for every credential failure: the server deliberately does not say which part was wrong.
  String get message {
    final base = _messages[code] ?? _readable();
    final detail = extra['detail'];
    if (code == 'SIGN_IN_FAILED' && detail != null) return '$base ($detail)';
    final rule = extra['rule'];
    if (code == 'WEAK_PASSWORD' && rule is String) return '$base It needs $rule.';
    return base;
  }

  /// A code without its own message still says why (OPEN_LOAN_EXISTS → "Open loan exists."). Only a real server
  /// failure, or a reply without a code, gets the generic line.
  String _readable() {
    if (status >= 500 || code.isEmpty || code == 'INTERNAL') return 'Something went wrong. Please try again.';
    final words = code.toLowerCase().replaceAll('_', ' ');
    return '${words[0].toUpperCase()}${words.substring(1)}.';
  }

  @override
  String toString() => 'ApiException($status, $code)';

  static const _messages = {
    'OPEN_LOAN_EXISTS': 'This customer still has an open loan (in review, approved or being repaid). They can be archived only after that loan is closed, rejected or cancelled.',
    'ACCOUNT_ERASED': "This customer's personal data has already been erased.",
    'ACCOUNT_ARCHIVED': 'This customer is archived: they can no longer sign in.',
    'USER_NOT_FOUND': 'That customer was not found.',
    'CANNOT_CHANGE_SELF': 'You cannot change your own account. Ask another super admin.',
    'CANNOT_RESET_OWN': 'You cannot reset your own account here. Ask another super admin.',
    'LAST_SUPER_ADMIN': 'This is the last super admin. Add another super admin first.',
    'DOCUMENT_NOT_READY': 'This document is still being prepared. Try again in a minute.',
    'DOCUMENT_REVOKED': 'This document was revoked (for example, its payment was reversed).',
    'DOCUMENT_NOT_FAILED': 'Only a document that failed can be retried.',
    'NO_SNAPSHOT': 'No accounting snapshot exists for this period yet.',
    'NO_PROOF': 'No payout proof has been added for this loan.',
    'NETWORK': 'Cannot reach SpeedMoney. Check your connection and try again.',
    'INVALID_CREDENTIALS': 'Incorrect email or password. After repeated failures the account is locked for a while.',
    'ACCOUNT_DISABLED': 'This admin account is disabled. Contact a super admin.',
    'VALIDATION_ERROR': 'Please check the details you entered.',
    'WEAK_PASSWORD': 'That password is too weak.',
    'RATE_LIMITED': 'Too many attempts. Please wait a few minutes.',
    'UNAUTHENTICATED': 'Your session has ended. Please sign in again.',
    'SESSION_EXPIRED': 'Your session has expired. Please sign in again.',
    'SIGN_IN_FAILED': 'Your credentials were accepted, but we could not finish signing you in. Please try again.',
    'SIGN_IN_TIMEOUT': 'Sign-in is taking too long. Check your connection and try again.',
    'FORBIDDEN': 'Your role does not allow this action.',
    'NOT_FOUND': 'That record was not found.',
    'INVALID_CODE': 'That code is not right. Check your authenticator app and try again.',
    'INVALID_CHALLENGE': 'This sign-in step expired. Please sign in again.',
    'BANNER_IMAGE_REQUIRED': 'Upload a picture before showing this banner.',
    'TOO_MANY_BANNERS': 'You already have the maximum number of banners. Delete one first.',
    'FILE_TOO_LARGE': 'That file is too large. Pictures must be under 700 KB; notary documents under 5 MB.',
    'UNSUPPORTED_FILE_TYPE': 'That file type is not allowed. Banners take JPG, PNG or WebP; notary documents take PDF, JPG or PNG.',
    'FILE_NOT_UPLOADED': 'The file did not upload. Please try again.',
    'INVALID_FILE_REF': 'That upload is no longer valid. Choose the file again and retry.',
    'VERSION_CONFLICT': 'Someone else changed this record. Reload and try again.',
    'ILLEGAL_TRANSITION': 'This loan is no longer in a state where that can be done. Reload to see its current status.',
    'OPEN_RETURNS': 'Resolve the open corrections first.',
    'DOCUMENTS_MISSING': 'The customer has not submitted documents yet.',
    'ALREADY_RETURNED': 'Those items were already returned to the customer.',
    'FIELD_NOT_RETURNABLE': 'One of those items can no longer be returned.',
    'FIELD_NOT_RETURNED': 'That item is not currently returned.',
    'LOAN_CLOSED_FOR_CHANGES': 'This loan can no longer be changed.',
    'NOT_AT_BANK_STAGE': 'This loan is not at the bank-verification stage.',
    'BANK_NOT_SUBMITTED': 'The customer has not submitted bank details yet.',
    'ALREADY_VERIFIED': 'Already verified.',
    'DISBURSEMENT_NOT_READY': 'KYC, bank verification and the signed sanction letter must all be complete first.',
    'ALREADY_STARTED': 'The payout was already started.',
    'NOT_STARTED': 'Start the payout first.',
    'SEPARATION_OF_DUTIES': 'A different person must confirm this payout (not the one who started it or verified the bank details).',
    'AMOUNT_MISMATCH': 'The amount must equal the net payout in the signed sanction letter.',
    'UTR_ALREADY_USED': 'That UTR was already used for another loan.',
    'DISBURSEMENT_IN_PROGRESS': 'A payout was already started, so this loan cannot be rejected.',
    'LOAN_NOT_ACTIVE': 'This loan is not active.',
    'DUPLICATE_PAYMENT': 'That payment reference was already recorded.',
    'OVERPAYMENT': 'The amount is more than what is still owed.',
    'ALREADY_REVERSED': 'That payment was already reversed.',
    'LOAN_REOPEN_BLOCKED': 'The customer has another open loan, so this one cannot be reopened.',
    'UNKNOWN_AGENT': 'No active agent with that id.',
    'PII_PURGED': 'The identity data for this loan was deleted under the retention policy.',
    'DOCUMENT_PURGED': 'That document was deleted under the retention policy.',
    'CHARGES_TOO_HIGH': 'Those charges would leave too little of the loan to pay out.',
    'UNKNOWN_CHARGE_CODE': 'A charge code on this product does not exist.',
    'IDEMPOTENCY_KEY_REUSED': 'This request was already sent with different details.',
    'ALREADY_RESOLVED': 'That is already resolved.',
    'NOT_RESOLVED': 'Resolve the complaint before closing it.',
    'GRIEVANCE_CLOSED': 'This complaint is closed.',
    'ALREADY_DECIDED': 'Someone has already decided this.',
    'FOUR_EYES': 'A different person must decide this request, not the one who asked.',
    'ADJUSTMENT_PENDING': 'This loan already has a request waiting for a decision.',
    'AMOUNT_EXCEEDS_OUTSTANDING': 'The amount is more than what is still owed on the loan.',
    'WRITE_OFF_NEEDS_OVERDUE': 'A write-off is only allowed on a loan that is well overdue.',
    'PAYMENT_NOT_FOUND': 'The gateway has no payment with that id.',
    'ALREADY_REFUNDED': 'That payment was already refunded.',
    'PAYMENT_NOT_REFUNDABLE': 'That payment cannot be refunded.',
    'PAYMENT_IN_LEDGER': 'That payment is already on a loan. Reverse it from the loan instead.',
    'AMOUNT_EXCEEDS_PAYMENT': 'The refund is more than the payment.',
    'PII_DECRYPT_FAILED': 'The stored identity data could not be read. Contact an engineer.',
  };
}

/// Thin JSON-over-HTTP client for the SpeedMoney server. Attaches the Firebase ID token.
class ApiClient {
  ApiClient({
    required this.baseUrl,
    required this.tokenProvider,
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _http = client ?? http.Client();

  final String baseUrl;
  final Future<String?> Function() tokenProvider;
  final Duration timeout;
  final http.Client _http;

  Future<Map<String, dynamic>> get(String path, {Map<String, String>? query}) => _send('GET', path, query: query);

  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic>? body,
    bool authenticated = true,
    Map<String, String>? headers,
  }) =>
      _send('POST', path, body: body ?? const {}, authenticated: authenticated, extraHeaders: headers);

  Future<Map<String, dynamic>> put(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) =>
      _send('PUT', path, body: body ?? const {}, extraHeaders: headers);

  Future<Map<String, dynamic>> delete(String path, {Map<String, dynamic>? body}) => _send('DELETE', path, body: body);

  /// Uploads raw bytes (e.g. a picture) as the request body with the given content type.
  Future<Map<String, dynamic>> putBytes(String path, List<int> bytes, {required String contentType}) =>
      _send('PUT', path, rawBody: bytes, extraHeaders: {'Content-Type': contentType});

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Map<String, dynamic>? body,
    bool authenticated = true,
    Map<String, String>? query,
    Map<String, String>? extraHeaders,
    List<int>? rawBody,
  }) async {
    final headers = <String, String>{
      'Accept': 'application/json',
      if (body != null && rawBody == null) 'Content-Type': 'application/json',
      ...?extraHeaders,
    };
    if (authenticated) {
      final token = await tokenProvider();
      if (token == null) throw ApiException(401, 'UNAUTHENTICATED');
      headers['Authorization'] = 'Bearer $token';
    }

    var uri = Uri.parse('$baseUrl$path');
    if (query != null && query.isNotEmpty) uri = uri.replace(queryParameters: query);
    final http.Response res;
    try {
      final req = switch (method) {
        'GET' => _http.get(uri, headers: headers),
        'DELETE' => _http.delete(uri, headers: headers, body: body == null ? null : jsonEncode(body)),
        'PUT' => _http.put(uri, headers: headers, body: rawBody ?? jsonEncode(body)),
        _ => _http.post(uri, headers: headers, body: jsonEncode(body)),
      };
      res = await req.timeout(timeout);
    } on TimeoutException {
      throw ApiException(0, 'NETWORK');
    } on http.ClientException {
      throw ApiException(0, 'NETWORK');
    }

    if (res.statusCode >= 200 && res.statusCode < 300) return _decode(res.body);
    final err = (_decode(res.body)['error'] as Map?)?.cast<String, dynamic>() ?? const {};
    throw ApiException(res.statusCode, err['code'] as String? ?? 'INTERNAL', Map.of(err)..remove('code'));
  }

  Map<String, dynamic> _decode(String raw) {
    if (raw.isEmpty) return const {}; // e.g. 204 on logout
    try {
      final v = jsonDecode(raw);
      return v is Map<String, dynamic> ? v : const {};
    } catch (_) {
      return const {};
    }
  }
}

final apiClientProvider = Provider<ApiClient>((ref) {
  final firebaseAuth = ref.watch(firebaseAuthProvider); // injected, so tests/overrides can swap it
  return ApiClient(
    baseUrl: AppConfig.backendOrigin,
    tokenProvider: () async {
      try {
        return await firebaseAuth.currentUser?.getIdToken();
      } on FirebaseAuthException catch (e) {
        // A user cached on the device that Firebase no longer accepts (deleted, disabled, from another project or a
        // wiped emulator) is "signed out": the call becomes a 401 and the app returns to the login screen.
        // Only a network failure stays retryable, so a flaky connection never logs the admin out.
        if (e.code == 'network-request-failed') rethrow;
        debugPrint('[SpeedMoney Admin] cached session rejected by Firebase: ${e.code}');
        return null;
      }
    },
  );
});
