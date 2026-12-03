import 'dart:async';

import 'package:razorpay_flutter/razorpay_flutter.dart';

import '../../../core/network/api_client.dart';
import '../../../core/theme/app_colors.dart';
import '../domain/online_checkout.dart';

/// Razorpay Standard Checkout (UPI, cards, netbanking) opened on the agent's phone.
class RazorpayOnlineCheckout implements OnlineCheckout {
  RazorpayOnlineCheckout({this.brandName = 'SpeedMoney Plus', Razorpay Function()? create}) : _create = create ?? Razorpay.new;

  final String brandName;
  final Razorpay Function() _create;

  static String _hex(int channel) => channel.toRadixString(16).padLeft(2, '0');
  static String themeHex() {
    const c = AppColors.primary;
    return '#${_hex((c.r * 255).round())}${_hex((c.g * 255).round())}${_hex((c.b * 255).round())}';
  }

  @override
  Future<bool> open({required String keyId, required String gatewayOrderId, required int amountPaise, required String description}) async {
    final razorpay = _create();
    final done = Completer<bool>();
    razorpay.on(Razorpay.EVENT_PAYMENT_SUCCESS, (PaymentSuccessResponse _) {
      if (!done.isCompleted) done.complete(true);
    });
    razorpay.on(Razorpay.EVENT_PAYMENT_ERROR, (PaymentFailureResponse r) {
      if (done.isCompleted) return;
      // Closing checkout (or pressing back) is not a failure.
      if (r.code == Razorpay.PAYMENT_CANCELLED) {
        done.complete(false);
      } else {
        done.completeError(ApiException(0, 'PAYMENT_FAILED'));
      }
    });
    razorpay.on(Razorpay.EVENT_EXTERNAL_WALLET, (ExternalWalletResponse _) {});
    try {
      razorpay.open({
        'key': keyId,
        'order_id': gatewayOrderId,
        'amount': amountPaise,
        'currency': 'INR',
        'name': brandName,
        'description': description,
        'theme': {'color': themeHex()},
        'retry': {'enabled': true, 'max_count': 2},
      });
      return await done.future;
    } finally {
      razorpay.clear();
    }
  }
}
