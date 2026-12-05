import '../../../core/auth/admin_permissions.dart';
import 'loan_models.dart';

/// Things staff can do on a loan screen.
enum LoanAction { approve, reject, returnItems, clearReturns, verifyBank, startPayout, confirmPayout, addPayoutProof, recordPayment, assignAgent, viewIdentity }

/// Which controls to SHOW for this loan and this admin. A convenience, not security: it mirrors the server's rules
/// (permissions + loan state + separation of duties) so staff are not offered buttons that would be refused.
/// The server re-checks everything, and its refusal is always shown to the user.
///
/// [payoutSeparation] mirrors the server setting: when on, whoever started the payout or verified the bank details
/// cannot confirm it; when off, any admin who may disburse can.
Set<LoanAction> availableActions(LoanDetail d, {required String? role, required String? adminId, bool payoutSeparation = true}) {
  bool can(String p) => roleCan(role, p);
  final changeable = d.status == LoanStatus.underReview || d.status == LoanStatus.approved;
  final c = d.checklist;
  return {
    if (can(AdminPermission.loansDecide) && d.status == LoanStatus.underReview && c.documentsSubmitted && !d.hasOpenReturns) LoanAction.approve,
    if (can(AdminPermission.loansDecide) && changeable && !d.payoutStarted) LoanAction.reject,
    if (can(AdminPermission.loansReview) && returnableNow(d).isNotEmpty) LoanAction.returnItems,
    if (can(AdminPermission.loansReview) && changeable && d.hasOpenReturns) LoanAction.clearReturns,
    if (can(AdminPermission.bankVerify) && d.status == LoanStatus.approved && c.bankSubmitted && !c.bankVerified && !d.hasOpenReturns) LoanAction.verifyBank,
    if (can(AdminPermission.loansDisburse) && d.readyToDisburse && !d.payoutStarted) LoanAction.startPayout,
    if (can(AdminPermission.loansDisburse) && d.readyToDisburse && d.payoutStarted && adminId != null && (!payoutSeparation || (adminId != d.disbursement.startedBy && adminId != d.bankVerifiedBy)))
      LoanAction.confirmPayout,
    // Paid out without proof (before proof existed): add it afterwards.
    if (can(AdminPermission.loansDisburse) && d.disbursement.disbursedAt != null && d.disbursement.proof == null) LoanAction.addPayoutProof,
    if (can(AdminPermission.paymentsRecord) && d.status == LoanStatus.active) ...{LoanAction.recordPayment, LoanAction.assignAgent},
    if (can(AdminPermission.piiRead) && d.aadhaarMasked != null) LoanAction.viewIdentity,
  };
}

/// The items that can still be sent back right now (the server refuses the rest).
List<String> returnableNow(LoanDetail d) {
  if (d.status != LoanStatus.underReview && d.status != LoanStatus.approved) return const [];
  final c = d.checklist;
  final open = d.returns.map((r) => r.field).toSet();
  final fields = <String>[
    if (c.documentsSubmitted && !c.kycVerified) ...['aadhaarNumber', 'panNumber', 'aadhaar', 'pan', 'selfie', 'signature', if (d.assetDocRequired) 'asset'],
    if (c.bankSubmitted && !c.bankVerified) 'bank',
    if (!c.agreementSigned) 'nominee',
  ];
  return fields.where((f) => !open.contains(f)).toList();
}

/// Whether the admin may reverse payments (shown per payment: only completed ones can be reversed).
bool canReversePayments(String? role) => roleCan(role, AdminPermission.paymentsReverse);
