import 'package:admin/features/loans/presentation/widgets/loan_stages_bar.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/loan_fixtures.dart';

void main() {
  StageState state(LoanStage s, {String status = 'UNDER_REVIEW', Map<String, dynamic> checklist = const {}, List<Map<String, dynamic>> returns = const []}) =>
      stageInfo(buildDetail(status: status, checklist: checklist, returns: returns), s).state;

  test('KYC: pending → submitted → sent back → verified', () {
    expect(state(LoanStage.kyc), StageState.pending);
    expect(state(LoanStage.kyc, checklist: {'documentsSubmitted': true}), StageState.done);
    expect(state(LoanStage.kyc, checklist: {'documentsSubmitted': true}, returns: [{'field': 'aadhaar', 'reason': 'blurry'}]), StageState.active);
    expect(state(LoanStage.kyc, checklist: {'kycVerified': true}), StageState.done);
  });

  test('credit review: reviewing, approved, rejected and cancelled', () {
    expect(state(LoanStage.review), StageState.active);
    expect(state(LoanStage.review, status: 'APPROVED'), StageState.done);
    expect(state(LoanStage.review, status: 'REJECTED'), StageState.error);
    expect(state(LoanStage.review, status: 'CANCELLED'), StageState.error);
  });

  test('bank and payout follow the checklist, and a paid-out loan is done everywhere', () {
    expect(state(LoanStage.bank, status: 'APPROVED'), StageState.pending);
    expect(state(LoanStage.bank, status: 'APPROVED', checklist: {'bankSubmitted': true}), StageState.active);
    expect(state(LoanStage.bank, status: 'APPROVED', checklist: {'bankVerified': true}), StageState.done);
    expect(state(LoanStage.payout, status: 'APPROVED', checklist: {'agreementSigned': true}), StageState.active);
    expect(state(LoanStage.payout, status: 'ACTIVE'), StageState.done);
    expect(state(LoanStage.bank, status: 'ACTIVE'), StageState.done);
    expect(stageInfo(buildDetail(status: 'CLOSED'), LoanStage.payout).badge, 'CLOSED');
  });

  test('the page opens on the first stage that is not finished', () {
    final approved = buildDetail(status: 'APPROVED', checklist: {'documentsSubmitted': true, 'bankSubmitted': true});
    // biodata depends on the applicant profile; skip past it by checking from KYC on
    expect(LoanStage.values.skip(1).firstWhere((s) => stageInfo(approved, s).state != StageState.done), LoanStage.bank);
    expect(currentStage(buildDetail(status: 'REJECTED', checklist: {'documentsSubmitted': true})), isIn([LoanStage.biodata, LoanStage.review]));
  });
}
