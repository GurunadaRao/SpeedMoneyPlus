import 'package:customer/features/inbox/domain/inbox_repository.dart';
import 'package:customer/features/inbox/presentation/inbox_providers.dart';
import 'package:customer/features/loans/domain/loan_models.dart';
import 'package:customer/features/loans/domain/loan_repository.dart';
import 'package:customer/features/loans/presentation/loan_providers.dart';
import 'package:customer/core/widgets/primary_pill_button.dart';
import 'package:customer/features/loans/presentation/screens/loan_step_screens.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

KeyFacts _kfs({required bool signed, List<int>? emiDays, String? selected}) => KeyFacts.fromJson({
      'kfsHash': 'h1${selected ?? ''}',
      'signed': signed,
      if (emiDays != null) 'emiChoice': {'frequency': 'monthly', 'days': emiDays, 'selected': selected},
      'kfs': {
        'borrower': {'name': 'Asha Rao'},
        'product': {'title': 'Gold Loan'},
        'terms': {'tenureMonths': 6, 'flatRateBps': 1200, 'frequency': 'monthly'},
        'quote': {
          'principalPaise': 5000000, 'interestPaise': 500000, 'totalPayablePaise': 5500000, 'instalments': List.filled(6, 916666),
          'charges': const [], 'netDisbursalPaise': 4900000, 'aprPercent': 28.4,
        },
      },
    });

class _Loans implements LoanRepository {
  _Loans(this.kfs);
  KeyFacts kfs;
  final chosen = <EmiStart>[];
  @override
  Future<KeyFacts> keyFacts(String loanId) async => kfs;
  @override
  Future<KeyFacts> chooseEmiStart(String loanId, EmiStart start) async {
    chosen.add(start);
    return kfs = _kfs(signed: false, emiDays: kfs.emiDays, selected: start.wire);
  }
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

class _Inbox implements InboxRepository {
  _Inbox(this.docs);
  final List<LoanDocument> docs;
  final opened = <String>[];
  @override
  Future<List<LoanDocument>> documents(String loanId) async => docs;
  @override
  Future<Uri> documentLink(String docId) async {
    opened.add(docId);
    return Uri.parse('https://example.test/$docId.pdf');
  }

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

LoanDocument _doc(String type, String status) =>
    LoanDocument.fromJson({'docId': 'gen_$type', 'type': type, 'title': type == 'agreement' ? 'Loan Agreement' : 'Receipt', 'status': status, 'serial': 'SM-AAAA-001'});

Future<_Inbox> _pump(WidgetTester t, {required bool signed, List<LoanDocument> docs = const [], _Loans? loans}) async {
  final inbox = _Inbox(docs);
  t.view.physicalSize = const Size(1080, 3200);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  await t.pumpWidget(ProviderScope(
    overrides: [loanRepositoryProvider.overrideWithValue(loans ?? _Loans(_kfs(signed: signed))), inboxRepositoryProvider.overrideWithValue(inbox)],
    child: const MaterialApp(home: AgreementScreen(loanId: 'ln_1')),
  ));
  await t.pumpAndSettle();
  return inbox;
}

void main() {
  testWidgets('after signing, the customer can open the signed agreement PDF', (t) async {
    final inbox = await _pump(t, signed: true, docs: [_doc('payment_receipt', 'active'), _doc('agreement', 'active')]);
    expect(find.text('Signed agreement (PDF)'), findsOneWidget);
    await t.tap(find.text('Open'));
    await t.pump();
    expect(inbox.opened, ['gen_agreement'], reason: 'the agreement, not another paper');
  });

  testWidgets('while the PDF is still being made it says so and offers a refresh', (t) async {
    await _pump(t, signed: true, docs: [_doc('agreement', 'preparing')]);
    expect(find.text('Being prepared — this takes a few seconds.'), findsOneWidget);
    expect(find.text('Open'), findsNothing);
    expect(find.byTooltip('Refresh'), findsOneWidget);
  });

  testWidgets('EMI start: shown with the office EMI day; signing waits for the choice; picking it records it', (t) async {
    final loans = _Loans(_kfs(signed: false, emiDays: [15]));
    await _pump(t, signed: false, loans: loans);
    expect(find.text('When should your EMIs start?'), findsOneWidget);
    expect(find.text('Your EMIs are due on the 15th of every month.'), findsOneWidget);
    expect(find.textContaining('If it arrives on or after the 15th, your EMIs start the next month.'), findsOneWidget);

    await t.tap(find.byType(Checkbox));
    await t.pump();
    expect(find.text('Choose when your EMIs start to continue.'), findsOneWidget);
    expect(t.widget<PrimaryPillButton>(find.byType(PrimaryPillButton)).onPressed, isNull, reason: 'cannot sign before choosing');

    await t.tap(find.text('This month'));
    await t.pumpAndSettle();
    expect(loans.chosen, [EmiStart.thisMonth]);
    expect(find.text('Choose when your EMIs start to continue.'), findsNothing);
    expect(t.widget<PrimaryPillButton>(find.byType(PrimaryPillButton)).onPressed, isNotNull, reason: 'chosen + accepted → can sign');
  });

  test('ordinal days read naturally', () {
    expect([1, 2, 3, 4, 11, 12, 13, 21, 22, 28].map(ordinalDay).toList(), ['1st', '2nd', '3rd', '4th', '11th', '12th', '13th', '21st', '22nd', '28th']);
  });

  testWidgets('before signing there is no PDF card, only the key facts and the sign button', (t) async {
    await _pump(t, signed: false);
    expect(find.text('Signed agreement (PDF)'), findsNothing);
    expect(find.text('Sign with OTP'), findsOneWidget);
  });
}
