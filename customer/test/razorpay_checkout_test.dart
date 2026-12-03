import 'package:customer/core/network/api_client.dart';
import 'package:customer/features/loans/data/razorpay_checkout.dart';
import 'package:customer/features/loans/domain/loan_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';

/// Stands in for the platform SDK: records the options, and plays back one outcome once checkout "opens".
class _FakeRazorpay implements Razorpay {
  _FakeRazorpay(this.outcome);
  final void Function(_FakeRazorpay) outcome;
  final handlers = <String, Function>{};
  Map<String, dynamic>? opened;
  var cleared = false;

  @override
  void on(String event, Function handler, {bool rawMap = false}) => handlers[event] = handler;
  @override
  void open(Map<String, dynamic> options) {
    opened = options;
    Future.microtask(() => outcome(this));
  }

  @override
  void clear() => cleared = true;

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

const _order = PaymentOrder(orderId: 'ord_aaaaaaaaaaaaaaaaaaaaaaaa', gatewayOrderId: 'order_Rz123', amountPaise: 216667, keyId: 'rzp_test_abc');

void main() {
  late List<String> verified;
  RazorpayCheckout checkout(_FakeRazorpay fake, {bool verifyFails = false}) => RazorpayCheckout(
        create: () => fake,
        verify: ({required loanId, required orderId, required paymentId, required signature}) async {
          verified.add('$loanId|$orderId|$paymentId|$signature');
          if (verifyFails) throw ApiException(400, 'INVALID_SIGNATURE');
        },
      );
  setUp(() => verified = []);

  test('success: opens checkout for the order, then confirms it with the server', () async {
    final fake = _FakeRazorpay((f) => f.handlers[Razorpay.EVENT_PAYMENT_SUCCESS]!(PaymentSuccessResponse('pay_X1', 'order_Rz123', 'sig1', const {})));
    expect(await checkout(fake).open(_order, loanId: 'ln_1', description: 'Personal Loan'), isTrue);
    expect(fake.opened, containsPair('order_id', 'order_Rz123'));
    expect(fake.opened, containsPair('amount', 216667));
    expect(fake.opened, containsPair('key', 'rzp_test_abc'));
    expect(fake.opened, containsPair('name', 'SpeedMoney Plus'));
    expect(verified, ['ln_1|ord_aaaaaaaaaaaaaaaaaaaaaaaa|pay_X1|sig1'], reason: 'our order id, Razorpay payment id and signature');
    expect(fake.cleared, isTrue);
  });

  test('closing checkout is not an error and tells the server nothing', () async {
    final fake = _FakeRazorpay((f) => f.handlers[Razorpay.EVENT_PAYMENT_ERROR]!(PaymentFailureResponse(Razorpay.PAYMENT_CANCELLED, 'cancelled', const {})));
    expect(await checkout(fake).open(_order, loanId: 'ln_1', description: 'x'), isFalse);
    expect(verified, isEmpty);
    expect(fake.cleared, isTrue);
  });

  test('a failed payment is reported in words, not confirmed', () async {
    final fake = _FakeRazorpay((f) => f.handlers[Razorpay.EVENT_PAYMENT_ERROR]!(PaymentFailureResponse(Razorpay.UNKNOWN_ERROR, 'declined', const {})));
    await expectLater(checkout(fake).open(_order, loanId: 'ln_1', description: 'x'), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'PAYMENT_FAILED')));
    expect(verified, isEmpty);
    expect(ApiException(0, 'PAYMENT_FAILED').message, contains('did not go through'));
  });

  test('if the server refuses the confirmation the customer is told, and checkout is still cleaned up', () async {
    final fake = _FakeRazorpay((f) => f.handlers[Razorpay.EVENT_PAYMENT_SUCCESS]!(PaymentSuccessResponse('pay_X1', 'order_Rz123', 'bad', const {})));
    await expectLater(checkout(fake, verifyFails: true).open(_order, loanId: 'ln_1', description: 'x'), throwsA(isA<ApiException>().having((e) => e.code, 'code', 'INVALID_SIGNATURE')));
    expect(fake.cleared, isTrue);
  });

  test('a success without payment id or signature is not trusted', () async {
    final fake = _FakeRazorpay((f) => f.handlers[Razorpay.EVENT_PAYMENT_SUCCESS]!(PaymentSuccessResponse(null, 'order_Rz123', null, const {})));
    await expectLater(checkout(fake).open(_order, loanId: 'ln_1', description: 'x'), throwsA(isA<ApiException>()));
    expect(verified, isEmpty);
  });
}
