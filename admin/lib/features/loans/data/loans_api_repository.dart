import 'dart:math';

import 'package:http/http.dart' as http;

import '../../../core/network/api_client.dart';
import '../../../core/network/signed_upload.dart';
import '../domain/loan_models.dart';
import '../domain/loans_repository.dart';

/// A fresh random key for each user-initiated action; the server replays the first answer if a retry reuses it.
String newIdempotencyKey() {
  final r = Random.secure();
  return 'adm_${List.generate(24, (_) => r.nextInt(16).toRadixString(16)).join()}';
}

/// `/api/admin/*` over HTTP. Maps responses to models; never interprets business rules.
class LoansApiRepository implements LoansRepository {
  LoansApiRepository(this._api, [http.Client? httpClient]) : _http = httpClient ?? http.Client();

  final ApiClient _api;

  /// Plain client for signed uploads (no base URL, no auth header).
  final http.Client _http;

  static const _base = '/api/admin/loans';

  @override
  Future<LoanPage> list({LoanStatus? status, int? cursor, int limit = 20}) async {
    final res = await _api.get(_base, query: {
      'limit': '$limit',
      if (status != null) 'status': status.wire,
      if (cursor != null) 'cursor': '$cursor',
    });
    return LoanPage.fromJson(res);
  }

  @override
  Future<LoanDetail> detail(String loanId) async => LoanDetail.fromJson(await _api.get('$_base/$loanId'));

  @override
  Future<List<LoanPayment>> payments(String loanId) async {
    final res = await _api.get('$_base/$loanId/payments');
    return (res['payments'] as List? ?? const []).map((p) => LoanPayment.fromJson((p as Map).cast<String, dynamic>())).toList();
  }

  Future<LoanDetail> _action(String loanId, String action, [Map<String, dynamic>? body, Map<String, String>? headers]) async =>
      LoanDetail.fromJson(await _api.post('$_base/$loanId/$action', body: body, headers: headers));

  @override
  Future<LoanDetail> approve(String loanId) => _action(loanId, 'approve');

  @override
  Future<LoanDetail> reject(String loanId, {required String remarks}) => _action(loanId, 'reject', {'remarks': remarks});

  @override
  Future<LoanDetail> returnFields(String loanId, {required List<String> fields, required String reason, String? note}) =>
      _action(loanId, 'return', {'fields': fields, 'reason': reason, if (note != null && note.isNotEmpty) 'note': note});

  @override
  Future<LoanDetail> clearReturns(String loanId, {required List<String> fields}) => _action(loanId, 'clear-return', {'fields': fields});

  @override
  Future<LoanDetail> verifyBank(String loanId) => _action(loanId, 'verify-bank');

  @override
  Future<LoanDetail> startDisbursement(String loanId) => _action(loanId, 'disbursement/start');

  @override
  Future<LoanDetail> confirmDisbursement(String loanId, {required String utr, required int amountPaise, String? remarks, String? proofFileRef}) =>
      _action(loanId, 'disbursement/confirm', {
        'utr': utr,
        'amountPaise': amountPaise,
        if (remarks != null && remarks.isNotEmpty) 'remarks': remarks,
        'proofFileRef': ?proofFileRef,
      }, {'Idempotency-Key': newIdempotencyKey()});

  @override
  Future<String> uploadPayoutProof(String loanId, {required List<int> bytes, required String mime}) async {
    final sign = await _api.post('$_base/$loanId/disbursement/proof/sign', body: {'mime': mime, 'sizeBytes': bytes.length});
    await putSignedUpload(_http, sign['upload'], bytes);
    return sign['fileRef'] as String;
  }

  @override
  Future<LoanDetail> attachPayoutProof(String loanId, {required String fileRef}) => _action(loanId, 'disbursement/proof', {'fileRef': fileRef});

  @override
  Future<({Uri url, String mime})> payoutProofLink(String loanId) async {
    final res = await _api.get('$_base/$loanId/disbursement/proof');
    return (url: Uri.parse(res['url'] as String), mime: res['mime'] as String? ?? '');
  }

  @override
  Future<void> recordPayment(String loanId, {required int amountPaise, required String channel, required String reference}) async {
    await _api.post('$_base/$loanId/payments', body: {'amountPaise': amountPaise, 'channel': channel, 'reference': reference});
  }

  @override
  Future<void> reversePayment(String paymentId, {required String reason}) async {
    await _api.post('/api/admin/payments/$paymentId/reverse', body: {'reason': reason});
  }

  @override
  Future<LoanDetail> assignAgent(String loanId, {required String? agentId}) => _action(loanId, 'assign-agent', {'agentId': agentId});

  @override
  Future<SensitiveIdentity> viewIdentity(String loanId) async => SensitiveIdentity.fromJson(await _api.get('$_base/$loanId/pii'));

  @override
  Future<Uri> documentLink(String loanId, String docId) async {
    final res = await _api.get('$_base/$loanId/documents/$docId/url');
    return Uri.parse(res['url'] as String);
  }

  @override
  Future<List<GeneratedDocument>> generatedDocuments(String loanId) async {
    final res = await _api.get('$_base/$loanId/generated-documents');
    return (res['documents'] as List? ?? const []).whereType<Map>().map((d) => GeneratedDocument.fromJson(d.cast<String, dynamic>())).toList();
  }

  @override
  Future<Uri> generatedDocumentLink(String docId) async => Uri.parse((await _api.get('/api/admin/generated-documents/$docId/download'))['url'] as String);

  @override
  Future<void> retryGeneratedDocument(String docId) async {
    await _api.post('/api/admin/generated-documents/$docId/retry');
  }
}
