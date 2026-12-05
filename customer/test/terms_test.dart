import 'package:customer/features/public_pages/data/terms_repository.dart';
import 'package:customer/features/public_pages/domain/terms_models.dart';
import 'package:customer/features/public_pages/presentation/screens/legal_policies_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeTerms implements TermsRepository {
  _FakeTerms({this.failFirst = false});

  final bool failFirst;
  int calls = 0;

  @override
  Future<TermsDocument> terms() async {
    calls += 1;
    if (failFirst && calls == 1) throw Exception('offline');
    return TermsDocument.fromJson({
      'version': 'v1',
      'title': 'Terms and Conditions',
      'clauses': [
        {'number': '3.1', 'title': 'Loan Sanction', 'paragraphs': ['The Lender may issue a sanction letter.']},
        {'number': '3.5', 'title': 'Repayment and Instalments', 'paragraphs': ['a. Every 15 days; or', 'b. Monthly.']},
      ],
    });
  }
}

Widget _app(TermsRepository repo) => ProviderScope(
      overrides: [termsRepositoryProvider.overrideWithValue(repo)],
      child: const MaterialApp(home: LegalPoliciesScreen(initialTab: 'terms')),
    );

void main() {
  test('TermsDocument skips malformed clauses and blank paragraphs', () {
    final t = TermsDocument.fromJson({
      'clauses': [
        {'number': '3.1', 'title': 'Ok', 'paragraphs': ['text', '  ', 7]},
        {'number': '3.2', 'title': ''},
        'garbage',
      ],
    });
    expect(t.clauses.map((c) => c.number), ['3.1']);
    expect(t.clauses.single.paragraphs, ['text']);
    expect(TermsDocument.fromJson({}).clauses, isEmpty);
  });

  testWidgets('the Terms tab shows the clauses from the server', (tester) async {
    await tester.pumpWidget(_app(_FakeTerms()));
    await tester.pumpAndSettle();
    expect(find.text('3.1 Loan Sanction'), findsOneWidget);
    expect(find.text('The Lender may issue a sanction letter.'), findsOneWidget);
    expect(find.text('3.5 Repayment and Instalments'), findsOneWidget);
    expect(find.text('a. Every 15 days; or'), findsOneWidget);
  });

  testWidgets('a failed load shows Retry, and Retry loads the Terms', (tester) async {
    final repo = _FakeTerms(failFirst: true);
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('3.1 Loan Sanction'), findsOneWidget);
    expect(repo.calls, 2);
  });
}
