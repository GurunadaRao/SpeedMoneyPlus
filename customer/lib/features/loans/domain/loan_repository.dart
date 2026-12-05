import 'dart:typed_data';

import 'loan_models.dart';

/// A picked file ready to upload: its bytes and what it is.
class PickedDocument {
  const PickedDocument({required this.bytes, required this.mime, required this.name});
  final Uint8List bytes;
  final String mime; // image/jpeg | image/png | application/pdf
  final String name;
}

/// The customer's loan API (`/api/loans`, `/api/referrals`). Every call is scoped to the signed-in customer by the
/// server; implementations must surface server refusals as `ApiException` with the server's code.
abstract interface class LoanRepository {
  Future<List<LoanProduct>> products();
  Future<LoanQuote> quote({required String productId, required int principalPaise, required int tenureMonths, required Frequency frequency});

  /// Sends the referrer a code; [name] is the referrer's name as the customer typed it (stored with the referral).
  Future<String> startReferral(String phone, {required String name});
  Future<void> resendReferral(String referralId);
  Future<void> verifyReferral(String referralId, String otp);

  /// Creates the application. [idempotencyKey] must stay the same when the customer retries the same submission.
  Future<Loan> apply({
    required String productId,
    required int principalPaise,
    required int tenureMonths,
    required Frequency frequency,
    required ApplicationDetails details,
    required String idempotencyKey,
  });

  Future<List<Loan>> myLoans();
  Future<Loan> loan(String loanId);
  Future<List<TimelineEvent>> timeline(String loanId);

  /// Uploads one document straight to storage through a signed URL and returns its server-chosen `fileRef`.
  Future<String> uploadDocument(String loanId, DocKind kind, PickedDocument file);
  Future<Loan> submitKyc(String loanId, {required String aadhaarNumber, required String panNumber, required Map<DocKind, String> fileRefs, required String idempotencyKey});
  Future<Loan> submitBank(String loanId, {required String holderName, required String accountNumber, required String ifsc, required String idempotencyKey});

  /// Corrects returned items. [changes] uses the server's resubmit keys (aadhaarNumber, panNumber, documents, bank, nominee).
  Future<Loan> resubmit(String loanId, {required int expectedVersion, required Map<String, dynamic> changes, required String idempotencyKey});

  Future<KeyFacts> keyFacts(String loanId);
  /// Records when EMIs start and returns the refreshed key facts (the choice is part of what is signed).
  Future<KeyFacts> chooseEmiStart(String loanId, EmiStart start);
  Future<String> startEsign(String loanId, String kfsHash);
  Future<void> verifyEsign(String loanId, {required String kfsHash, required String proofId, required String otp});

  Future<RepaymentSchedule> schedule(String loanId);

  /// A short-lived link to the payout proof the office attached, and its file type.
  Future<({Uri url, String mime})> payoutProof(String loanId);
  Future<List<LoanPayment>> payments(String loanId);
  /// After checkout: gives the server Razorpay's signature so the payment is recorded at once (the webhook is the backup).
  Future<void> verifyPayment(String loanId, {required String orderId, required String paymentId, required String signature});
  Future<PaymentOrder> createPaymentOrder(String loanId, {int? amountPaise});
}
