import 'dart:async';

import 'package:razorpay_flutter/razorpay_flutter.dart';

import '../../../core/network/api_client.dart';
import '../domain/loan_models.dart';
import '../presentation/loan_providers.dart';

/// Tells the server the payment succeeded, with the signature Razorpay returned. The server checks the signature and
/// asks Razorpay itself for the payment's amount and status, so nothing the app says can move money on its own.
typedef VerifyPayment = Future<void> Function({required String loanId, required String orderId, required String paymentId, required String signature});

/// Razorpay Standard Checkout (UPI, cards, netbanking, wallets) for one order. Returns true once the payment is
/// confirmed by the server, false when the customer closed checkout, and throws [ApiException] when it failed.
class RazorpayCheckout implements PaymentCheckout {
  RazorpayCheckout({required this.verify, this.brandName = 'SpeedMoney Plus', Razorpay Function()? create}) : _create = create ?? Razorpay.new;

  final VerifyPayment verify;
  final String brandName;
  final Razorpay Function() _create;

  @override
  Future<bool> open(PaymentOrder order, {required String loanId, required String description}) async {
    final razorpay = _create();
    final done = Completer<PaymentSuccessResponse?>();
    razorpay.on(Razorpay.EVENT_PAYMENT_SUCCESS, (PaymentSuccessResponse r) => done.isCompleted ? null : done.complete(r));
    razorpay.on(Razorpay.EVENT_PAYMENT_ERROR, (PaymentFailureResponse r) {
      if (done.isCompleted) return;
      // The customer closed checkout (or pressed back): not an error.
      if (r.code == Razorpay.PAYMENT_CANCELLED) {
        done.complete(null);
      } else {
        done.completeError(ApiException(0, 'PAYMENT_FAILED'));
      }
    });
    razorpay.on(Razorpay.EVENT_EXTERNAL_WALLET, (ExternalWalletResponse _) {});
    try {
      razorpay.open({
        'key': order.keyId,
        'order_id': order.gatewayOrderId,
        'amount': order.amountPaise,
        'currency': 'INR',
        'name': brandName,
        'description': description,
        'theme': {'color': '#00785A'},
        'retry': {'enabled': true, 'max_count': 2},
      });
      final success = await done.future;
      if (success == null) return false;
      final paymentId = success.paymentId, signature = success.signature;
      if (paymentId == null || signature == null) throw ApiException(0, 'PAYMENT_FAILED');
      await verify(loanId: loanId, orderId: order.orderId, paymentId: paymentId, signature: signature);
      return true;
    } finally {
      razorpay.clear();
    }
  }
}
