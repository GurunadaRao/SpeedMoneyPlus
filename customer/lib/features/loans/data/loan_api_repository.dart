import 'package:http/http.dart' as http;

import '../../../core/network/api_client.dart';
import '../domain/loan_models.dart';
import '../domain/loan_repository.dart';

/// [LoanRepository] over the SpeedMoney server. Documents go straight to storage through the server's signed URL;
/// only the resulting `fileRef` is sent back to the API.
class LoanApiRepository implements LoanRepository {
  LoanApiRepository(this._api, this._http);

  final ApiClient _api;
  final http.Client _http;

  static const _uploadTimeout = Duration(seconds: 60);

  List<Map<String, dynamic>> _list(Map<String, dynamic> res, String key) =>
      (res[key] as List? ?? const []).map((e) => (e as Map).cast<String, dynamic>()).toList();

  @override
  Future<List<LoanProduct>> products() async => _list(await _api.get('/api/loans/products'), 'products').map(LoanProduct.fromJson).toList();

  @override
  Future<LoanQuote> quote({required String productId, required int principalPaise, required int tenureMonths, required Frequency frequency}) async {
    final res = await _api.post('/api/loans/quote', body: {'productId': productId, 'principalPaise': principalPaise, 'tenureMonths': tenureMonths, 'frequency': frequency.wire});
    return LoanQuote.fromJson(res['quote']);
  }

  @override
  Future<String> startReferral(String phone, {required String name}) async =>
      (await _api.post('/api/referrals/start', body: {'phone': phone, 'name': name}))['referralId'] as String;

  @override
  Future<void> resendReferral(String referralId) => _api.post('/api/referrals/resend', body: {'referralId': referralId});

  @override
  Future<void> verifyReferral(String referralId, String otp) => _api.post('/api/referrals/verify', body: {'referralId': referralId, 'otp': otp});

  @override
  Future<Loan> apply({
    required String productId,
    required int principalPaise,
    required int tenureMonths,
    required Frequency frequency,
    required ApplicationDetails details,
    required String idempotencyKey,
  }) async {
    final res = await _api.post(
      '/api/loans',
      idempotencyKey: idempotencyKey,
      body: {
        'productId': productId,
        'principalPaise': principalPaise,
        'tenureMonths': tenureMonths,
        'frequency': frequency.wire,
        'employmentType': details.employmentType,
        'monthlyIncomePaise': details.monthlyIncomePaise,
        'employerName': details.employerName,
        'employerAddress': details.employerAddress,
        'nominee': details.nominee.toJson(),
        'referralId': ?details.referralId,
      },
    );
    return Loan.fromJson(res);
  }

  @override
  Future<List<Loan>> myLoans() async => _list(await _api.get('/api/loans'), 'loans').map(Loan.fromJson).toList();

  @override
  Future<Loan> loan(String loanId) async => Loan.fromJson(await _api.get('/api/loans/$loanId'));

  @override
  Future<List<TimelineEvent>> timeline(String loanId) async => _list(await _api.get('/api/loans/$loanId/timeline'), 'events')
      .map((e) => TimelineEvent(type: e['type'] as String? ?? '', title: e['title'] as String? ?? '', at: DateTime.tryParse(e['at'] as String? ?? '')?.toLocal() ?? DateTime(1970)))
      .toList();

  @override
  Future<String> uploadDocument(String loanId, DocKind kind, PickedDocument file) async {
    final signed = await _api.post('/api/loans/$loanId/uploads/sign', body: {'kind': kind.wire, 'mime': file.mime, 'sizeBytes': file.bytes.length});
    final upload = (signed['upload'] as Map).cast<String, dynamic>();
    final headers = (upload['headers'] as Map? ?? const {}).map((k, v) => MapEntry('$k', '$v'));
    final http.Response res;
    try {
      res = await _http.put(Uri.parse(upload['url'] as String), headers: headers, body: file.bytes).timeout(_uploadTimeout);
    } on Exception {
      throw ApiException(0, 'NETWORK');
    }
    if (res.statusCode < 200 || res.statusCode >= 300) throw ApiException(res.statusCode, 'FILE_NOT_UPLOADED');
    return signed['fileRef'] as String;
  }

  @override
  Future<Loan> submitKyc(String loanId, {required String aadhaarNumber, required String panNumber, required Map<DocKind, String> fileRefs, required String idempotencyKey}) async {
    final res = await _api.post('/api/loans/$loanId/kyc', idempotencyKey: idempotencyKey, body: {
      'aadhaarNumber': aadhaarNumber,
      'panNumber': panNumber,
      'documents': {for (final e in fileRefs.entries) e.key.wire: {'fileRef': e.value}},
    });
    return Loan.fromJson(res);
  }

  @override
  Future<Loan> submitBank(String loanId, {required String holderName, required String accountNumber, required String ifsc, required String idempotencyKey}) async {
    final res = await _api.post('/api/loans/$loanId/bank', idempotencyKey: idempotencyKey, body: {'accountHolderName': holderName, 'accountNumber': accountNumber, 'ifsc': ifsc});
    return Loan.fromJson(res);
  }

  @override
  Future<Loan> resubmit(String loanId, {required int expectedVersion, required Map<String, dynamic> changes, required String idempotencyKey}) async {
    final res = await _api.post('/api/loans/$loanId/resubmit', idempotencyKey: idempotencyKey, body: {'expectedVersion': expectedVersion, ...changes});
    return Loan.fromJson(res);
  }

  @override
  Future<KeyFacts> keyFacts(String loanId) async => KeyFacts.fromJson(await _api.get('/api/loans/$loanId/kfs'));

  @override
  Future<KeyFacts> chooseEmiStart(String loanId, EmiStart start) async =>
      KeyFacts.fromJson(await _api.post('/api/loans/$loanId/emi-start', body: {'start': start.wire}));

  @override
  Future<String> startEsign(String loanId, String kfsHash) async => (await _api.post('/api/loans/$loanId/esign/start', body: {'kfsHash': kfsHash}))['proofId'] as String;

  @override
  Future<void> verifyEsign(String loanId, {required String kfsHash, required String proofId, required String otp}) =>
      _api.post('/api/loans/$loanId/esign/verify', body: {'kfsHash': kfsHash, 'proofId': proofId, 'otp': otp});

  @override
  Future<RepaymentSchedule> schedule(String loanId) async => RepaymentSchedule.fromJson(await _api.get('/api/loans/$loanId/schedule'));

  @override
  Future<({Uri url, String mime})> payoutProof(String loanId) async {
    final res = await _api.get('/api/loans/$loanId/disbursement/proof');
    return (url: Uri.parse(res['url'] as String), mime: res['mime'] as String? ?? '');
  }

  @override
  Future<List<LoanPayment>> payments(String loanId) async => _list(await _api.get('/api/loans/$loanId/payments'), 'payments').map(LoanPayment.fromJson).toList();

  @override
  Future<void> verifyPayment(String loanId, {required String orderId, required String paymentId, required String signature}) async {
    await _api.post('/api/loans/$loanId/payments/verify', body: {'orderId': orderId, 'razorpayPaymentId': paymentId, 'razorpaySignature': signature});
  }

  @override
  Future<PaymentOrder> createPaymentOrder(String loanId, {int? amountPaise}) async =>
      PaymentOrder.fromJson(await _api.post('/api/loans/$loanId/payments/order', body: {'amountPaise': ?amountPaise}));
}
