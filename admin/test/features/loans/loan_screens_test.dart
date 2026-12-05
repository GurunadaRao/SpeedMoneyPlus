import 'package:admin/core/network/api_client.dart';
import 'package:admin/features/auth/domain/admin_auth_repository.dart';
import 'package:admin/features/auth/presentation/auth_providers.dart';
import 'package:admin/features/loans/domain/loan_models.dart';
import 'package:admin/features/loans/presentation/loans_providers.dart';
import 'package:admin/features/loans/presentation/screens/loan_detail_screen.dart';
import 'package:admin/features/loans/presentation/screens/loans_queue_screen.dart';
import 'package:admin/features/notary/data/notary_repository.dart';
import 'package:admin/features/notary/domain/notary_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/loan_fixtures.dart';
import '../../support/viewport.dart';

const _ready = {'documentsSubmitted': true, 'kycVerified': true, 'bankSubmitted': true, 'bankVerified': true, 'agreementSigned': true};

/// What the file picker returns in these tests (a payment screenshot).
const _screenshot = NotaryFile(name: 'transfer.png', bytes: [1, 2, 3, 4]);

Future<void> _pumpDetail(WidgetTester tester, FakeLoansRepository repo, AdminProfile me) async {
  applyViewport(tester, const Size(900, 4000));
  await tester.pumpWidget(const SizedBox()); // tear down any previous scope so provider overrides apply afresh
  await tester.pumpWidget(ProviderScope(
    overrides: [
      loansRepositoryProvider.overrideWithValue(repo),
      adminProfileProvider.overrideWith((ref) async => me),
      notaryFilePickerProvider.overrideWithValue(() async => _screenshot),
    ],
    // The console shell supplies the Scaffold in the app; a test supplies its own.
    child: const MaterialApp(home: Scaffold(body: LoanDetailScreen(loanId: 'ln_aaaaaaaaaaaaaaaaaaaaaaaa'))),
  ));
  await tester.pumpAndSettle();
}

Finder _button(String label) => find.widgetWithText(FilledButton, label);

/// Opens a stage of the archive stage bar (sections are grouped per stage).
Future<void> _stage(WidgetTester tester, String title) async {
  await tester.ensureVisible(find.text(title)); // the bar scrolls sideways on narrow screens
  await tester.pumpAndSettle();
  await tester.tap(find.text(title));
  await tester.pumpAndSettle();
}

void main() {
  group('loan detail', () {
    testWidgets('shows the loan with masked identity and the real numbers, never the full identifiers', (tester) async {
      await _pumpDetail(tester, FakeLoansRepository(), underwriter);
      expect(find.text('Salary Advance'), findsOneWidget);
      expect(find.text('Under review'), findsWidgets);
      expect(find.text('₹9,450'), findsOneWidget); // paid out
      expect(find.text('₹13,000'), findsOneWidget); // total repayable
      expect(find.text('− ₹500'), findsOneWidget); // platform charge
      await _stage(tester, 'KYC Docs');
      expect(find.text('XXXX XXXX 7058'), findsOneWidget);
      expect(find.textContaining('999941057058'), findsNothing);
      expect(find.textContaining('ABCPE1234F'), findsNothing);
      await _stage(tester, 'Bio-Data');
      expect(find.text('Rahul Sharma (spouse)'), findsOneWidget);
    });

    testWidgets('an underwriter is offered review actions; support is offered none', (tester) async {
      await _pumpDetail(tester, FakeLoansRepository(), underwriter);
      expect(find.text('Approve'), findsOneWidget);
      expect(find.text('Reject'), findsOneWidget);
      expect(find.text('Send back for correction'), findsOneWidget);
      expect(find.text('Record a payment'), findsNothing);

      await _pumpDetail(tester, FakeLoansRepository(), supportAdmin);
      expect(find.text('Actions'), findsNothing);
      expect(find.text('Approve'), findsNothing);
      expect(find.text('View full'), findsNothing);
    });

    testWidgets('approve: confirm first, then the server is asked, then the result is shown', (tester) async {
      final repo = FakeLoansRepository();
      await _pumpDetail(tester, repo, underwriter);
      await tester.tap(_button('Approve'));
      await tester.pumpAndSettle();
      expect(find.text('Approve this loan?'), findsOneWidget);
      expect(repo.calls.where((c) => c == 'approve'), isEmpty, reason: 'nothing is sent before confirming');
      await tester.tap(_button('Approve').last);
      await tester.pumpAndSettle();
      expect(repo.calls, contains('approve'));
      expect(find.text('Loan approved.'), findsOneWidget);
    });

    testWidgets('cancelling the confirmation sends nothing', (tester) async {
      final repo = FakeLoansRepository();
      await _pumpDetail(tester, repo, underwriter);
      await tester.tap(_button('Approve'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(repo.calls, isNot(contains('approve')));
    });

    testWidgets("the server's refusal is shown in plain language, and the loan is reloaded", (tester) async {
      final repo = FakeLoansRepository();
      await _pumpDetail(tester, repo, underwriter);
      repo.failWith = ApiException(409, 'OPEN_RETURNS');
      final loads = repo.calls.length;
      await tester.tap(_button('Approve'));
      await tester.pumpAndSettle();
      await tester.tap(_button('Approve').last);
      await tester.pumpAndSettle();
      expect(find.text('Resolve the open corrections first.'), findsOneWidget);
      expect(repo.calls.length, greaterThan(loads));
    });

    testWidgets('reject needs a real reason before anything is sent', (tester) async {
      final repo = FakeLoansRepository();
      await _pumpDetail(tester, repo, underwriter);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Reject'));
      await tester.pumpAndSettle();
      await tester.tap(_button('Reject').last);
      await tester.pumpAndSettle();
      expect(find.text('Enter at least 5 characters.'), findsOneWidget);
      expect(repo.calls.where((c) => c.startsWith('reject')), isEmpty);

      await tester.enterText(find.byType(TextField), 'Income could not be verified');
      await tester.tap(_button('Reject').last);
      await tester.pumpAndSettle();
      expect(repo.calls, contains('reject:Income could not be verified'));
      expect(find.text('Loan rejected.'), findsOneWidget);
    });

    testWidgets('send back: choose items and give a reason', (tester) async {
      final repo = FakeLoansRepository();
      await _pumpDetail(tester, repo, underwriter);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Send back for correction'));
      await tester.pumpAndSettle();
      await tester.tap(_button('Send back'));
      await tester.pumpAndSettle();
      expect(find.text('Choose at least one item.'), findsOneWidget);

      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Selfie')));
      await tester.pump();
      await tester.tap(_button('Send back'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Give the customer a reason'), findsOneWidget);

      await tester.enterText(find.widgetWithText(TextField, 'Reason (shown to the customer)'), 'Photo is too dark');
      await tester.tap(_button('Send back'));
      await tester.pumpAndSettle();
      expect(repo.calls, contains('return:selfie:Photo is too dark'));
    });

    testWidgets('full identity is fetched on request, shown in a dialog, and gone when it closes', (tester) async {
      final repo = FakeLoansRepository();
      await _pumpDetail(tester, repo, underwriter);
      expect(repo.calls, isNot(contains('identity')), reason: 'not loaded until asked');
      await _stage(tester, 'KYC Docs');
      await tester.tap(find.text('View full'));
      await tester.pumpAndSettle();
      expect(repo.calls, contains('identity'));
      expect(find.text('9999 4105 7058'), findsOneWidget);
      expect(find.text('ABCPE1234F'), findsOneWidget);
      expect(find.textContaining('audit log'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('9999 4105 7058'), findsNothing);
      expect(find.textContaining('50100123456789'), findsNothing);
    });

    testWidgets('payout: the starter cannot confirm; a different admin can, with the fixed net amount', (tester) async {
      LoanDetail started() => buildDetail(status: 'APPROVED', checklist: _ready, bank: bankJson, review: {'bankVerifiedBy': 'adm_c'}, disbursement: {'startedBy': 'adm_a'});

      await _pumpDetail(tester, FakeLoansRepository(initial: started()), adminA);
      expect(find.text('Confirm payout'), findsNothing);
      expect(find.text('Start payout'), findsNothing);

      final repo = FakeLoansRepository(initial: started());
      await _pumpDetail(tester, repo, adminB);
      await tester.tap(_button('Confirm payout'));
      await tester.pumpAndSettle();
      expect(find.textContaining('₹9,450'), findsWidgets);
      await tester.tap(_button('Confirm payout').last);
      await tester.pumpAndSettle();
      expect(find.text('UTR must be 8–30 letters or digits.'), findsOneWidget);
      expect(find.text('Add a screenshot of the transfer as proof.'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Bank UTR'), 'hdfcr512345678');
      await tester.tap(_button('Confirm payout').last);
      await tester.pumpAndSettle();
      expect(repo.calls.where((c) => c.startsWith('confirmPayout')), isEmpty, reason: 'no payout without proof');

      await tester.tap(find.text('Add payment screenshot (JPG, PNG, PDF)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('transfer.png'), findsOneWidget);
      await tester.tap(_button('Confirm payout').last);
      await tester.pumpAndSettle();
      expect(repo.calls, containsAllInOrder(['uploadProof:image/png:4', 'confirmPayout:HDFCR512345678:945000:payout/ref']));
    });

    testWidgets('payout proof: added later on a loan paid out without it; viewable once there', (tester) async {
      Map<String, Object?> paidOut([Map<String, Object?>? proof]) =>
          {'startedBy': 'adm_a', 'confirmedBy': 'adm_b', 'utr': 'HDFCR512345678', 'disbursedAt': '2026-12-03T05:00:00.000Z', 'amountPaise': 945000, 'proof': ?proof};
      final summary = {'outstandingPaise': 1300000, 'paidPaise': 0, 'nextDueDate': '2027-01-10', 'overdue': false};

      final repo = FakeLoansRepository(initial: buildDetail(status: 'ACTIVE', checklist: _ready, bank: bankJson, summary: summary, disbursement: paidOut()));
      await _pumpDetail(tester, repo, adminA);
      await _stage(tester, 'e-Sign & Payout');
      expect(find.text('Payout proof: not added yet'), findsOneWidget);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Add payout proof'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Add proof'));
      await tester.pumpAndSettle();
      expect(repo.calls, containsAllInOrder(['uploadProof:image/png:4', 'attachProof:payout/ref']));

      final withProof = FakeLoansRepository(initial: buildDetail(status: 'ACTIVE', checklist: _ready, bank: bankJson, summary: summary, disbursement: paidOut({'mime': 'application/pdf', 'uploadedAt': '2026-12-03T05:00:00.000Z'})));
      await _pumpDetail(tester, withProof, underwriter);
      await _stage(tester, 'e-Sign & Payout');
      expect(find.text('Add payout proof'), findsNothing);
      expect(find.text('Payout proof (visible to the customer)'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'View'));
      await tester.pumpAndSettle();
      expect(withProof.calls, contains('proofLink'));
    });

    testWidgets('recording a payment validates the amount against what is owed', (tester) async {
      final repo = FakeLoansRepository(initial: buildDetail(status: 'ACTIVE', checklist: _ready, bank: bankJson, summary: {'outstandingPaise': 1300000, 'paidPaise': 0, 'nextDueDate': '2027-01-10', 'overdue': false}));
      await _pumpDetail(tester, repo, adminA);
      await tester.tap(_button('Record a payment'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Amount (₹)'), '99999');
      await tester.enterText(find.widgetWithText(TextField, 'Bank reference / receipt no.'), 'short');
      await tester.tap(_button('Record'));
      await tester.pumpAndSettle();
      expect(find.textContaining('still owed'), findsWidgets);
      expect(find.text('Bank reference: 8–60 letters, digits, - or _.'), findsOneWidget);
      expect(repo.calls.where((c) => c.startsWith('pay:')), isEmpty);

      await tester.enterText(find.widgetWithText(TextField, 'Amount (₹)'), '2166.67');
      await tester.enterText(find.widgetWithText(TextField, 'Bank reference / receipt no.'), 'UPI20261210');
      await tester.tap(_button('Record'));
      await tester.pumpAndSettle();
      expect(repo.calls, contains('pay:216667:bank_transfer:UPI20261210'));
    });

    testWidgets('payments list: reverse is offered to senior roles only', (tester) async {
      final payment = LoanPayment.fromJson({'paymentId': 'pay_1', 'amountPaise': 216667, 'channel': 'upi', 'status': 'completed', 'receiptNo': 'RCPT-1', 'reference': 'REF12345'});
      final active = buildDetail(status: 'ACTIVE', checklist: _ready, bank: bankJson, summary: {'outstandingPaise': 1, 'paidPaise': 1});

      final repo = FakeLoansRepository(initial: active)..paymentList = [payment];
      await _pumpDetail(tester, repo, adminA);
      await _stage(tester, 'e-Sign & Payout');
      expect(find.text('Reverse'), findsOneWidget);
      await tester.tap(find.text('Reverse'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Bank returned the transfer');
      await tester.tap(_button('Reverse').last);
      await tester.pumpAndSettle();
      expect(repo.calls, contains('reverse:pay_1:Bank returned the transfer'));

      await _pumpDetail(tester, FakeLoansRepository(initial: active)..paymentList = [payment], underwriter);
      await _stage(tester, 'e-Sign & Payout');
      expect(find.text('Reverse'), findsNothing);
    });

    testWidgets('a load failure offers a retry', (tester) async {
      final repo = FakeLoansRepository(failWith: ApiException(0, 'NETWORK'));
      await _pumpDetail(tester, repo, underwriter);
      expect(find.textContaining('Cannot reach SpeedMoney'), findsOneWidget);
      repo.failWith = null;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Salary Advance'), findsOneWidget);
    });
  });

  // Regression: in the app the loan page lives in the console shell's NESTED navigator while dialogs go on the root
  // one. The confirm dialog used to close itself with the page's context, which popped the page instead — the whole
  // console went black on "Approve". This reproduces the real layout (GoRouter + ShellRoute).
  group('inside the console shell (nested navigator)', () {
    Future<FakeLoansRepository> pumpInShell(WidgetTester tester, FakeLoansRepository repo) async {
      applyViewport(tester, const Size(900, 4000));
      final router = GoRouter(initialLocation: '/loans/ln_aaaaaaaaaaaaaaaaaaaaaaaa', routes: [
        ShellRoute(
          builder: (_, _, child) => Scaffold(appBar: AppBar(title: const Text('Console')), body: child),
          routes: [GoRoute(path: '/loans/:id', builder: (_, s) => LoanDetailScreen(loanId: s.pathParameters['id']!))],
        ),
      ]);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(ProviderScope(
        overrides: [loansRepositoryProvider.overrideWithValue(repo), adminProfileProvider.overrideWith((ref) async => underwriter)],
        child: MaterialApp.router(routerConfig: router),
      ));
      await tester.pumpAndSettle();
      return repo;
    }

    testWidgets('Approve → confirm closes only the dialog; the loan page stays and the approval is sent', (tester) async {
      final repo = await pumpInShell(tester, FakeLoansRepository());
      await tester.tap(_button('Approve'));
      await tester.pumpAndSettle();
      expect(find.text('Approve this loan?'), findsOneWidget);
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.widgetWithText(FilledButton, 'Approve')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(LoanDetailScreen), findsOneWidget, reason: 'the page under the dialog must not be popped');
      expect(find.text('Salary Advance'), findsOneWidget);
      expect(repo.calls, contains('approve'));
      await tester.pump(const Duration(seconds: 5)); // snackbar
    });

    testWidgets('Cancel closes only the dialog and sends nothing', (tester) async {
      final repo = await pumpInShell(tester, FakeLoansRepository());
      await tester.tap(_button('Approve'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(LoanDetailScreen), findsOneWidget);
      expect(repo.calls, isNot(contains('approve')));
    });
  });

  group('review queue', () {
    LoanListItem item(String id, {String status = 'UNDER_REVIEW', bool docs = true, String? name, String? agent}) => LoanListItem.fromJson({
          ...loanJson(status: status, checklist: {'documentsSubmitted': docs}),
          'loanId': id,
          'applicant': {'name': name, 'phoneMasked': 'XXXXXX4321'},
          'agentName': agent,
        });

    Future<FakeLoansRepository> pumpQueue(WidgetTester tester, FakeLoansRepository repo) async {
      final router = GoRouter(routes: [
        GoRoute(path: '/', builder: (_, _) => const Scaffold(body: LoansQueueScreen())),
        GoRoute(path: '/admin/requests/:id', builder: (_, s) => Scaffold(body: Text('detail ${s.pathParameters['id']}'))),
      ]);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(ProviderScope(overrides: [loansRepositoryProvider.overrideWithValue(repo)], child: MaterialApp.router(routerConfig: router)));
      await tester.pumpAndSettle();
      return repo;
    }

    testWidgets('lists loans with amounts, status and what needs attention; opens one on tap', (tester) async {
      final repo = FakeLoansRepository(page: LoanPage(items: [item('ln_1'), item('ln_2', docs: false)]));
      await pumpQueue(tester, repo);
      expect(find.text('₹10,000'), findsNWidgets(2));
      expect(find.text('Needs review'), findsOneWidget, reason: 'only the loan with documents waiting');
      await tester.tap(find.text('₹10,000').first);
      await tester.pumpAndSettle();
      expect(find.text('detail ln_1'), findsOneWidget);
    });

    testWidgets('choosing a status asks the server for that status', (tester) async {
      final repo = FakeLoansRepository(page: LoanPage(items: [item('ln_1')]));
      await pumpQueue(tester, repo);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Approved'));
      await tester.pumpAndSettle();
      expect(repo.calls, containsAllInOrder(['list:null:null', 'list:APPROVED:null']));
    });

    testWidgets('load more continues from the cursor and appends', (tester) async {
      final repo = FakeLoansRepository(page: LoanPage(items: [item('ln_1')], nextCursor: 123));
      await pumpQueue(tester, repo);
      repo.page = LoanPage(items: [item('ln_2')]);
      await tester.tap(find.text('Load more'));
      await tester.pumpAndSettle();
      expect(repo.calls, contains('list:null:123'));
      expect(find.text('Load more'), findsNothing, reason: 'no cursor left');
      expect(find.text('₹10,000'), findsNWidgets(2));
    });

    testWidgets('cards show applicant, masked phone and agent; search narrows by name, phone digits or agent', (tester) async {
      final repo = FakeLoansRepository(page: LoanPage(items: [
        item('ln_1', name: 'Priya Sharma', agent: 'Suresh'),
        item('ln_2', name: 'Ravi Kumar'),
      ]));
      await pumpQueue(tester, repo);
      expect(find.text('Priya Sharma'), findsOneWidget);
      expect(find.text('XXXXXX4321'), findsNWidgets(2));
      expect(find.text('Agent: Suresh'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'ravi');
      await tester.pumpAndSettle();
      expect(find.text('Priya Sharma'), findsNothing);
      expect(find.text('Ravi Kumar'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'suresh');
      await tester.pumpAndSettle();
      expect(find.text('Priya Sharma'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'nobody');
      await tester.pumpAndSettle();
      expect(find.text('No Matching Applications'), findsOneWidget);
      await tester.tap(find.text('Clear Search'));
      await tester.pumpAndSettle();
      expect(find.text('Ravi Kumar'), findsOneWidget);
    });

    testWidgets('a customer without a finished profile shows as "Applicant"', (tester) async {
      await pumpQueue(tester, FakeLoansRepository(page: LoanPage(items: [item('ln_9')])));
      expect(find.text('Applicant'), findsOneWidget);
    });

    testWidgets('empty and error states', (tester) async {
      await pumpQueue(tester, FakeLoansRepository());
      expect(find.text('No Loan Applications Found'), findsOneWidget);

      final failing = FakeLoansRepository(failWith: ApiException(500, 'INTERNAL'));
      await pumpQueue(tester, failing);
      expect(find.text('Retry'), findsOneWidget);
    });
  });

  group('no overflow on phones and tablets', () {
    overflowSweep('loan detail, every stage', (t) async {
      final detail = detailJson(
        status: 'ACTIVE',
        checklist: _ready,
        bank: bankJson,
        returns: [
          {'field': 'bank', 'reason': 'Account number does not match the passbook photo supplied by the customer', 'raisedAt': '2026-12-01T10:00:00.000Z'},
        ],
        signedAt: '2026-12-02T10:00:00.000Z',
      );
      final repo = FakeLoansRepository(initial: LoanDetail.fromJson(detail))
        ..paymentList = [
          LoanPayment.fromJson({'paymentId': 'pay_1', 'amountPaise': 21666700, 'channel': 'bank_transfer', 'status': 'reversed', 'receiptNo': 'RCPT-2026-000000123456', 'reference': 'UTR-HDFC-ABCDEFGHIJKL-0001', 'createdAt': '2026-12-03T05:00:00.000Z'}),
        ]
        ..generated = [
          GeneratedDocument.fromJson({'docId': 'g1', 'type': 'agreement', 'title': 'Loan Agreement and Key Facts Statement', 'serial': 'SM-AAAAAAAA-0001', 'status': 'failed', 'generatedAt': '2026-12-02T09:00:00.000Z', 'lastError': 'Template rendering failed because of a missing field'}),
        ];
      await _pumpDetail(t, repo, underwriter);
      for (final stage in ['Bio-Data', 'KYC Docs', 'Credit Review', 'Bank Details', 'e-Sign & Payout']) {
        await _stage(t, stage);
      }
    });

    overflowSweep('loan detail, under review with actions', (t) async {
      await _pumpDetail(t, FakeLoansRepository(), underwriter);
      for (final stage in ['KYC Docs', 'Credit Review', 'Bank Details', 'e-Sign & Payout']) {
        await _stage(t, stage);
      }
    });

    overflowSweep('loans queue with long names', (t) async {
      LoanListItem item(String id, String status) => LoanListItem.fromJson({
            ...loanJson(status: status),
            'loanId': id,
            'applicant': {'name': 'Venkata Subramanian Ramakrishnan Iyer Junior', 'phoneMasked': 'XXXXXX4321'},
            'agentName': 'Mohammed Abdul Rahman Siddiqui Khan',
          });
      final repo = FakeLoansRepository(page: LoanPage(items: [item('ln_1', 'UNDER_REVIEW'), item('ln_2', 'ACTIVE')], nextCursor: 5));
      final router = GoRouter(routes: [GoRoute(path: '/', builder: (_, _) => const Scaffold(body: LoansQueueScreen()))]);
      applyViewport(t, const Size(400, 800));
      await t.pumpWidget(ProviderScope(overrides: [loansRepositoryProvider.overrideWithValue(repo)], child: MaterialApp.router(routerConfig: router)));
      await t.pumpAndSettle();
    });
  });
}
