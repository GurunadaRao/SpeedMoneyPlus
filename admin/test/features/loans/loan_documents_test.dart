import 'package:admin/features/auth/domain/admin_auth_repository.dart';
import 'package:admin/features/auth/presentation/auth_providers.dart';
import 'package:admin/features/loans/domain/loan_models.dart';
import 'package:admin/features/loans/presentation/loans_providers.dart';
import 'package:admin/features/loans/presentation/screens/loan_detail_screen.dart';
import 'package:admin/features/loans/presentation/widgets/loan_document_panels.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/loan_fixtures.dart';

const _signed = {'documentsSubmitted': true, 'kycVerified': true, 'bankSubmitted': true, 'bankVerified': true, 'agreementSigned': true};

Future<void> _open(WidgetTester t, FakeLoansRepository repo, AdminProfile me, String stage) async {
  t.view.physicalSize = const Size(900, 4000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(const SizedBox());
  await t.pumpWidget(ProviderScope(
    overrides: [loansRepositoryProvider.overrideWithValue(repo), adminProfileProvider.overrideWith((ref) async => me)],
    child: const MaterialApp(home: Scaffold(body: LoanDetailScreen(loanId: 'ln_aaaaaaaaaaaaaaaaaaaaaaaa'))),
  ));
  await t.pumpAndSettle();
  await t.ensureVisible(find.text(stage));
  await t.pumpAndSettle();
  await t.tap(find.text(stage));
  await t.pumpAndSettle();
}

Finder _inKyc(String text) => find.descendant(of: find.byType(KycDocumentsPanel), matching: find.text(text));

GeneratedDocument _gen(String id, String title, String status) =>
    GeneratedDocument.fromJson({'docId': id, 'type': 'agreement', 'title': title, 'serial': 'SM-AAAAAAAA-00${id.length}', 'status': status, 'generatedAt': '2026-12-02T09:00:00.000Z'});

void main() {
  group('KYC documents panel', () {
    testWidgets('one card per required document: uploaded vs pending, with the count', (t) async {
      await _open(t, FakeLoansRepository(), underwriter, 'KYC Docs');
      expect(find.text('KYC Documents'), findsOneWidget);
      expect(find.text('2/4 FILES'), findsOneWidget); // aadhaar + selfie of aadhaar, pan, selfie, signature
      expect(_inKyc('UPLOADED'), findsNWidgets(2));
      expect(_inKyc('PENDING'), findsNWidgets(2)); // the stage bar has its own PENDING badges
      expect(find.text('Waiting for the customer to upload 2 more'), findsOneWidget);
      expect(find.text('Property / Asset Document'), findsNothing); // not required for this loan
    });

    testWidgets('a picture opens inside the app through an audited short-lived link', (t) async {
      final repo = FakeLoansRepository();
      await _open(t, repo, underwriter, 'KYC Docs');
      await t.tap(find.text('View Aadhaar Card'));
      await t.pumpAndSettle();
      expect(repo.calls, contains('doc:doc_a'));
      expect(find.byType(InteractiveViewer), findsOneWidget); // in-app viewer, pinch to zoom
      await t.tap(find.byTooltip('Close'));
      await t.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsNothing);
    });

    testWidgets('a role without pii.read sees the status but cannot open files', (t) async {
      await _open(t, FakeLoansRepository(), supportAdmin, 'KYC Docs');
      expect(find.text('UPLOADED'), findsNWidgets(2));
      expect(find.textContaining('View '), findsNothing);
    });

    testWidgets('asset document card appears when the loan needs one; a sent-back item is flagged', (t) async {
      final repo = FakeLoansRepository(initial: buildDetail(assetDocRequired: true, returns: [
        {'field': 'aadhaar', 'reason': 'blurry'},
      ]));
      await _open(t, repo, underwriter, 'KYC Docs');
      expect(find.text('2/5 FILES'), findsOneWidget);
      expect(find.text('Property / Asset Document'), findsOneWidget);
      expect(_inKyc('SENT BACK'), findsOneWidget);
    });
  });

  group('e-Sign evidence panel', () {
    testWidgets('before signing: nothing to open, explains what comes', (t) async {
      final repo = FakeLoansRepository(initial: buildDetail(status: 'APPROVED', checklist: const {'documentsSubmitted': true, 'kycVerified': true}));
      await _open(t, repo, adminA, 'e-Sign & Payout');
      expect(find.text('e-Sign Evidence'), findsOneWidget);
      expect(find.text('NOT SIGNED'), findsOneWidget);
      expect(find.text('View'), findsNothing);
    });

    testWidgets('signed: KFS hash, generated PDFs, view and retry', (t) async {
      final repo = FakeLoansRepository(initial: LoanDetail.fromJson(detailJson(status: 'APPROVED', checklist: _signed, bank: bankJson, signedAt: '2026-12-02T08:30:00.000Z')))
        ..generated = [_gen('gen_agr', 'Loan Agreement', 'active'), _gen('gen_rcpt', 'Payment Receipt', 'failed')];
      await _open(t, repo, adminA, 'e-Sign & Payout');
      expect(find.text('SIGNED'), findsWidgets);
      expect(find.text('f' * 64), findsOneWidget); // KFS SHA-256
      expect(find.text('Loan Agreement'), findsOneWidget);
      expect(find.text('ACTIVE'), findsOneWidget);
      expect(find.text('FAILED'), findsOneWidget);

      await t.tap(find.text('Retry'));
      await t.pumpAndSettle();
      expect(repo.calls, contains('retryGen:gen_rcpt'));
      await t.pump(const Duration(seconds: 5));
    });

    testWidgets('an underwriter can view the agreement but not re-queue a failed PDF', (t) async {
      final repo = FakeLoansRepository(initial: LoanDetail.fromJson(detailJson(status: 'APPROVED', checklist: _signed, signedAt: '2026-12-02T08:30:00.000Z')))
        ..generated = [_gen('gen_rcpt', 'Payment Receipt', 'failed')];
      await _open(t, repo, underwriter, 'e-Sign & Payout');
      expect(find.text('Retry'), findsNothing);
    });
  });
}
