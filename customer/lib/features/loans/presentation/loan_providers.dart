import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../data/loan_api_repository.dart';
import '../data/razorpay_checkout.dart';
import '../domain/loan_models.dart';
import '../domain/loan_repository.dart';

final loanRepositoryProvider = Provider<LoanRepository>(
  (ref) => LoanApiRepository(ref.watch(apiClientProvider), ref.watch(httpClientProvider)),
);

final loanProductsProvider = FutureProvider.autoDispose<List<LoanProduct>>((ref) => ref.watch(loanRepositoryProvider).products());

final loanProductProvider = FutureProvider.autoDispose.family<LoanProduct?, String>((ref, productId) async {
  final all = await ref.watch(loanProductsProvider.future);
  return all.where((p) => p.productId == productId).firstOrNull;
});

final myLoansProvider = FutureProvider.autoDispose<List<Loan>>((ref) => ref.watch(loanRepositoryProvider).myLoans());

/// The customer's open loan (under review, approved or active), if any. There is at most one.
final currentLoanProvider = FutureProvider.autoDispose<Loan?>((ref) async {
  final loans = await ref.watch(myLoansProvider.future);
  return loans.where((l) => l.status.isOpen).firstOrNull;
});

final loanProvider = FutureProvider.autoDispose.family<Loan, String>((ref, loanId) => ref.watch(loanRepositoryProvider).loan(loanId));
final loanTimelineProvider = FutureProvider.autoDispose.family<List<TimelineEvent>, String>((ref, loanId) => ref.watch(loanRepositoryProvider).timeline(loanId));
final keyFactsProvider = FutureProvider.autoDispose.family<KeyFacts, String>((ref, loanId) => ref.watch(loanRepositoryProvider).keyFacts(loanId));
final scheduleProvider = FutureProvider.autoDispose.family<RepaymentSchedule, String>((ref, loanId) => ref.watch(loanRepositoryProvider).schedule(loanId));
final paymentsProvider = FutureProvider.autoDispose.family<List<LoanPayment>, String>((ref, loanId) => ref.watch(loanRepositoryProvider).payments(loanId));

/// After any change to a loan, re-read it everywhere it is shown.
void refreshLoans(WidgetRef ref, [String? loanId]) {
  ref.invalidate(myLoansProvider);
  if (loanId != null) {
    ref.invalidate(loanProvider(loanId));
    ref.invalidate(loanTimelineProvider(loanId));
    ref.invalidate(scheduleProvider(loanId));
    ref.invalidate(paymentsProvider(loanId));
    ref.invalidate(keyFactsProvider(loanId));
  }
}

/// Opens the gateway's checkout for an order. Returns true when the customer completed the payment; the server
/// records it from the gateway's signed callback, so the app only refreshes afterwards.
abstract interface class PaymentCheckout {
  Future<bool> open(PaymentOrder order, {required String loanId, required String description});
}

/// Kept for tests and platforms without the Razorpay SDK: checkout reports itself unavailable.
class UnavailablePaymentCheckout implements PaymentCheckout {
  const UnavailablePaymentCheckout();

  @override
  Future<bool> open(PaymentOrder order, {required String loanId, required String description}) async => throw ApiException(0, 'PAYMENT_PROVIDER_UNAVAILABLE');
}

/// Razorpay checkout; after a successful payment the order is confirmed with the server (which re-checks it with Razorpay).
final paymentCheckoutProvider = Provider<PaymentCheckout>((ref) => RazorpayCheckout(
      verify: ({required loanId, required orderId, required paymentId, required signature}) =>
          ref.read(loanRepositoryProvider).verifyPayment(loanId, orderId: orderId, paymentId: paymentId, signature: signature),
    ));
