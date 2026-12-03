import '../../../core/network/api_client.dart';
import '../domain/finance_ops_models.dart';
import '../domain/finance_ops_repository.dart';

/// `/api/admin/adjustments` and `/api/admin/payment-reviews` over HTTP.
class FinanceOpsApiRepository implements FinanceOpsRepository {
  FinanceOpsApiRepository(this._api);
  final ApiClient _api;

  @override
  Future<List<Adjustment>> adjustments({String? status}) async {
    final body = await _api.get('/api/admin/adjustments', query: {'status': ?status});
    return (body['adjustments'] as List? ?? const []).map((e) => Adjustment.fromJson((e as Map).cast<String, dynamic>())).toList();
  }

  @override
  Future<void> requestAdjustment(String loanId, {required AdjustmentKind kind, int? amountPaise, required String reason}) async {
    await _api.post('/api/admin/loans/$loanId/adjustments', body: {'kind': kind.wire, 'amountPaise': ?amountPaise, 'reason': reason});
  }

  @override
  Future<void> decideAdjustment(String adjId, {required bool approve, required String note}) async {
    await _api.post('/api/admin/adjustments/$adjId/decide', body: {'approve': approve, 'note': note});
  }

  @override
  Future<PaymentReviews> paymentReviews() async => PaymentReviews.fromJson(await _api.get('/api/admin/payment-reviews'));

  @override
  Future<void> refund({required String gatewayPaymentId, int? amountPaise, required String reason}) async {
    await _api.post('/api/admin/payment-reviews/refund', body: {'gatewayPaymentId': gatewayPaymentId, 'amountPaise': ?amountPaise, 'reason': reason});
  }

  @override
  Future<void> resolveParked(String eventId, {required String note}) async {
    await _api.post('/api/admin/payment-reviews/$eventId/resolve', body: {'note': note});
  }
}
