import 'loan_models.dart';

/// Everything the admin console does with loans. Screens and notifiers depend on this interface only
/// (HTTP lives in `data/`), so tests can swap in a fake. Every method throws `ApiException` on failure.
abstract interface class LoansRepository {
  /// One page of the review queue; pass the previous page's `nextCursor` for the next one.
  Future<LoanPage> list({LoanStatus? status, int? cursor, int limit = 20});

  Future<LoanDetail> detail(String loanId);
  Future<List<LoanPayment>> payments(String loanId);

  // Review
  Future<LoanDetail> approve(String loanId);
  Future<LoanDetail> reject(String loanId, {required String remarks});
  Future<LoanDetail> returnFields(String loanId, {required List<String> fields, required String reason, String? note});
  Future<LoanDetail> clearReturns(String loanId, {required List<String> fields});
  Future<LoanDetail> verifyBank(String loanId);

  // Payout (two different people)
  Future<LoanDetail> startDisbursement(String loanId);
  Future<LoanDetail> confirmDisbursement(String loanId, {required String utr, required int amountPaise, String? remarks, String? proofFileRef});

  // Payout proof (screenshot / bank advice of the transfer; the customer sees it too)
  /// Signs and uploads the file; returns the `fileRef` to pass to [confirmDisbursement] or [attachPayoutProof].
  Future<String> uploadPayoutProof(String loanId, {required List<int> bytes, required String mime});
  Future<LoanDetail> attachPayoutProof(String loanId, {required String fileRef});
  Future<({Uri url, String mime})> payoutProofLink(String loanId);

  // Repayment
  Future<void> recordPayment(String loanId, {required int amountPaise, required String channel, required String reference});
  Future<void> reversePayment(String paymentId, {required String reason});
  Future<LoanDetail> assignAgent(String loanId, {required String? agentId});

  // Audited access to sensitive data
  Future<SensitiveIdentity> viewIdentity(String loanId);
  Future<Uri> documentLink(String loanId, String docId);

  // Generated PDFs (agreement, disbursement letter, EMI invoices, No Objection Certificate)
  Future<List<GeneratedDocument>> generatedDocuments(String loanId);
  Future<Uri> generatedDocumentLink(String docId);
  Future<void> retryGeneratedDocument(String docId);
}
