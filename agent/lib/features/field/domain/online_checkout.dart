/// Opens the payment gateway's checkout on this phone so the customer can pay the online part of a collection.
///
/// Returns true when the gateway reports success, false when checkout was closed without paying, and throws an
/// [ApiException] (`PAYMENT_FAILED`) when the payment failed. Whether the money really arrived is always decided by
/// the server (`GET /api/agent/collections/:id`), never by this result alone.
abstract interface class OnlineCheckout {
  Future<bool> open({required String keyId, required String gatewayOrderId, required int amountPaise, required String description});
}
