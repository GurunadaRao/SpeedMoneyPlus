import 'package:admin/features/loans/domain/loan_actions.dart';
import 'package:admin/features/loans/domain/loan_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/loan_fixtures.dart';

Set<LoanAction> actionsFor(LoanDetail d, String role, [String id = 'adm_x']) => availableActions(d, role: role, adminId: id);

void main() {
  group('models parse the server contract', () {
    test('detail: terms, quote, checklist, masked identity, documents, schedule', () {
      final d = LoanDetail.fromJson(detailJson(
        status: 'ACTIVE',
        checklist: {'documentsSubmitted': true, 'kycVerified': true, 'bankSubmitted': true, 'bankVerified': true, 'agreementSigned': true},
        bank: bankJson,
        summary: {'outstandingPaise': 1083333, 'paidPaise': 216667, 'nextDueDate': '2027-02-10', 'overdue': true, 'instalmentCount': 6},
        disbursement: {'startedBy': 'adm_a', 'confirmedBy': 'adm_b', 'utr': 'HDFCR512345678', 'disbursedAt': '2026-12-10T05:00:00.000Z', 'amountPaise': 945000},
        review: {'bankVerifiedBy': 'adm_c'},
        schedule: [
          {'n': 1, 'dueDate': '2027-01-10', 'duePaise': 216667, 'paidPaise': 216667, 'status': 'paid'},
          {'n': 2, 'dueDate': '2027-02-10', 'duePaise': 216667, 'paidPaise': 0, 'status': 'due'},
        ],
        signedAt: '2026-12-05T08:00:00.000Z',
      ));
      expect(d.status, LoanStatus.active);
      expect([d.principalPaise, d.tenureMonths, d.flatRateBps, d.frequency], [1000000, 6, 3000, 'monthly']);
      expect(d.quote.netDisbursalPaise, 945000);
      expect(d.quote.charges.map((c) => c.label), ['Platform charge', 'Service charge']);
      expect(d.quote.instalments, hasLength(6));
      expect(d.quote.aprPercent, closeTo(119.4, 0.001));
      expect(d.aadhaarMasked, 'XXXX XXXX 7058');
      expect(d.bank!.accountMasked, 'XXXXXXXXXX6789');
      expect(d.bank!.nameMatches, isTrue);
      expect(d.summary!.overdue, isTrue);
      expect(d.disbursement.startedBy, 'adm_a');
      expect(d.bankVerifiedBy, 'adm_c');
      expect(d.documents.map((x) => x.kind), ['aadhaar', 'selfie']);
      expect(d.schedule.map((i) => i.status), ['paid', 'due']);
      expect(d.agreementSignedAt, isNotNull);
      expect(d.referralPhone, '+919833333333');
    });

    test('missing optional parts are null/empty rather than crashing', () {
      final d = LoanDetail.fromJson({'loan': {'loanId': 'ln_x', 'status': 'REJECTED', 'terms': {}, 'quote': {}, 'checklist': {}}});
      expect(d.status, LoanStatus.rejected);
      expect([d.bank, d.summary, d.agreementSignedAt, d.aadhaarMasked], [null, null, null, null]);
      expect([d.documents, d.schedule, d.returns], [isEmpty, isEmpty, isEmpty]);
      expect(LoanStatus.parse('SOMETHING_NEW'), LoanStatus.underReview, reason: 'an unknown status never crashes the list');
      expect(d.applicant, isNull);
    });

    test('applicant biodata comes from the onboarding profile block', () {
      final d = LoanDetail.fromJson({
        'loan': {'loanId': 'ln_x', 'status': 'UNDER_REVIEW', 'terms': {}, 'quote': {}, 'checklist': {}},
        'applicant': {
          'firstName': 'Priya', 'lastName': 'Sharma', 'dob': '1992-04-12', 'gender': 'prefer_not_to_say', 'email': 'p@example.com', 'phone': '+919700000001',
          'address': {'line1': '12 MG Road', 'line2': '', 'city': 'Pune', 'state': 'Maharashtra', 'pincode': '411001', 'country': 'IN'},
        },
      });
      final a = d.applicant!;
      expect([a.name, a.dob, a.gender, a.email, a.phone], ['Priya Sharma', '1992-04-12', 'prefer not to say', 'p@example.com', '+919700000001']);
      expect(a.address, '12 MG Road, Pune, Maharashtra, 411001');
    });

    test('list item and page', () {
      final page = LoanPage.fromJson({
        'loans': [loanJson(returns: [{'field': 'selfie'}], summary: {'outstandingPaise': 5, 'overdue': true}, assignedAgentId: 'agt_1')],
        'nextCursor': 1764583200000,
      });
      expect(page.nextCursor, 1764583200000);
      final i = page.items.single;
      expect([i.productTitle, i.principalPaise, i.openReturns, i.overdue, i.outstandingPaise, i.assignedAgentId], ['Salary Advance', 1000000, 1, true, 5, 'agt_1']);
      expect(LoanPage.fromJson({'loans': []}).nextCursor, isNull);
    });
  });

  group('which actions are offered (mirrors server rules; the server still decides)', () {
    test('under review with documents: underwriter can approve, reject and send back; support nothing; admin can too', () {
      final d = buildDetail();
      expect(actionsFor(d, 'underwriter'), {LoanAction.approve, LoanAction.reject, LoanAction.returnItems, LoanAction.viewIdentity});
      expect(actionsFor(d, 'support'), isEmpty);
      expect(actionsFor(d, 'admin'), containsAll({LoanAction.approve, LoanAction.reject, LoanAction.returnItems}));
    });

    test('nothing to approve before documents arrive, or while items are sent back', () {
      expect(actionsFor(buildDetail(checklist: {}), 'underwriter'), isNot(contains(LoanAction.approve)));
      final sentBack = buildDetail(returns: [{'field': 'selfie', 'reason': 'blurry'}]);
      final a = actionsFor(sentBack, 'underwriter');
      expect(a, isNot(contains(LoanAction.approve)));
      expect(a, contains(LoanAction.clearReturns));
      expect(returnableNow(sentBack), isNot(contains('selfie')), reason: 'already sent back');
    });

    test('what can be sent back depends on the stage', () {
      expect(returnableNow(buildDetail(checklist: {'documentsSubmitted': true})), ['aadhaarNumber', 'panNumber', 'aadhaar', 'pan', 'selfie', 'signature', 'nominee']);
      expect(returnableNow(buildDetail(checklist: {'documentsSubmitted': true}, assetDocRequired: true)), contains('asset'));
      final approved = buildDetail(status: 'APPROVED', checklist: {'documentsSubmitted': true, 'kycVerified': true, 'bankSubmitted': true});
      expect(returnableNow(approved), ['bank', 'nominee'], reason: 'verified documents are final');
      final signed = buildDetail(status: 'APPROVED', checklist: {'documentsSubmitted': true, 'kycVerified': true, 'bankSubmitted': true, 'bankVerified': true, 'agreementSigned': true});
      expect(returnableNow(signed), isEmpty);
      expect(returnableNow(buildDetail(status: 'ACTIVE')), isEmpty);
    });

    test('bank verification only for approved loans with submitted, unreturned bank details', () {
      final waiting = buildDetail(status: 'APPROVED', checklist: {'documentsSubmitted': true, 'kycVerified': true, 'bankSubmitted': true}, bank: bankJson);
      expect(actionsFor(waiting, 'underwriter'), contains(LoanAction.verifyBank));
      expect(actionsFor(waiting, 'support'), isEmpty);
      expect(actionsFor(buildDetail(status: 'APPROVED', checklist: {'documentsSubmitted': true, 'kycVerified': true}), 'underwriter'), isNot(contains(LoanAction.verifyBank)));
    });

    test('payout: two different people, neither the bank verifier; money roles only', () {
      const all = {'documentsSubmitted': true, 'kycVerified': true, 'bankSubmitted': true, 'bankVerified': true, 'agreementSigned': true};
      final ready = buildDetail(status: 'APPROVED', checklist: all, bank: bankJson, review: {'bankVerifiedBy': 'adm_c'});
      expect(actionsFor(ready, 'admin', 'adm_a'), contains(LoanAction.startPayout));
      expect(actionsFor(ready, 'underwriter', 'adm_uw'), isNot(contains(LoanAction.startPayout)), reason: 'underwriters cannot move money');
      expect(actionsFor(ready, 'admin', 'adm_a'), isNot(contains(LoanAction.confirmPayout)), reason: 'not started yet');

      final started = buildDetail(status: 'APPROVED', checklist: all, bank: bankJson, review: {'bankVerifiedBy': 'adm_c'}, disbursement: {'startedBy': 'adm_a'});
      final starter = actionsFor(started, 'admin', 'adm_a');
      expect(starter, isNot(contains(LoanAction.startPayout)));
      expect(starter, isNot(contains(LoanAction.confirmPayout)), reason: 'the starter cannot confirm');
      expect(actionsFor(started, 'admin', 'adm_c'), isNot(contains(LoanAction.confirmPayout)), reason: 'the bank verifier cannot confirm');
      expect(actionsFor(started, 'admin', 'adm_b'), contains(LoanAction.confirmPayout));
      expect(availableActions(started, role: 'admin', adminId: null), isNot(contains(LoanAction.confirmPayout)));
      expect(actionsFor(started, 'admin', 'adm_b'), isNot(contains(LoanAction.reject)), reason: 'a started payout blocks rejection');
    });

    test('repayment actions only while the loan is active, for payment roles', () {
      final active = buildDetail(status: 'ACTIVE', checklist: {'documentsSubmitted': true, 'kycVerified': true}, summary: {'outstandingPaise': 1, 'paidPaise': 0});
      expect(actionsFor(active, 'admin'), containsAll({LoanAction.recordPayment, LoanAction.assignAgent}));
      expect(actionsFor(active, 'underwriter'), isNot(contains(LoanAction.recordPayment)));
      expect(actionsFor(buildDetail(status: 'CLOSED'), 'admin'), isNot(contains(LoanAction.recordPayment)));
      expect(canReversePayments('admin'), isTrue);
      expect(canReversePayments('underwriter'), isFalse);
    });

    test('full identity view needs the permission and submitted KYC', () {
      expect(actionsFor(buildDetail(), 'underwriter'), contains(LoanAction.viewIdentity));
      expect(actionsFor(buildDetail(), 'support'), isNot(contains(LoanAction.viewIdentity)));
      final none = LoanDetail.fromJson({'loan': {...loanJson(), 'kyc': null}});
      expect(actionsFor(none, 'underwriter'), isNot(contains(LoanAction.viewIdentity)));
    });
  });
}
