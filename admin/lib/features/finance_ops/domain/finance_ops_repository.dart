import 'finance_ops_models.dart';

/// Waivers, write-offs, parked gateway payments and refunds. Every method throws `ApiException` on failure.
abstract interface class FinanceOpsRepository {
  /// [status] is pending, approved or rejected; null lists all.
  Future<List<Adjustment>> adjustments({String? status});

  /// A waiver needs [amountPaise]; a write-off must not have one (the server refuses the wrong combination).
  Future<void> requestAdjustment(String loanId, {required AdjustmentKind kind, int? amountPaise, required String reason});

  /// The person who decides must differ from the one who asked (the server answers FOUR_EYES otherwise).
  Future<void> decideAdjustment(String adjId, {required bool approve, required String note});

  Future<PaymentReviews> paymentReviews();

  /// A null [amountPaise] refunds the whole payment.
  Future<void> refund({required String gatewayPaymentId, int? amountPaise, required String reason});
  Future<void> resolveParked(String eventId, {required String note});
}
