import 'package:customer/features/statements/domain/statement_models.dart';
import 'package:customer/features/statements/domain/statement_repository.dart';
import 'package:customer/features/statements/presentation/statement_screen.dart';
import 'package:customer/features/support/domain/support_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeStatements implements StatementRepository {
  _FakeStatements(this.value);
  final LoanStatement value;
  @override
  Future<LoanStatement> statement(String loanId) async => value;
}

const _statementJson = {
  'loanId': 'ln_1',
  'asOf': '2026-12-01',
  'lines': [
    {'date': '2026-11-01', 'type': 'disbursed', 'description': 'Loan paid out', 'debitPaise': 100000, 'creditPaise': 0, 'balancePaise': 100000},
  ],
  'upcoming': [
    {'n': 2, 'dueDate': '2026-12-15', 'duePaise': 50000, 'paidPaise': 0},
  ],
  'totals': {'paidPaise': 0, 'balancePaise': 100000},
};

Widget _app(Widget child, List<Override> overrides) => ProviderScope(overrides: overrides, child: MaterialApp(home: child));

void main() {
  test('UserPrefs round-trips through the wire format', () {
    const p = UserPrefs(language: 'hi', sms: false, quietEnabled: true, quietStart: '22:00');
    final back = UserPrefs.fromJson(p.toJson());
    expect(back.language, 'hi');
    expect(back.sms, isFalse);
    expect(back.quietStart, '22:00');
  });

  test('LoanStatement parses lines, totals and upcoming dues', () {
    final s = LoanStatement.fromJson(_statementJson);
    expect(s.lines.single.debitPaise, 100000);
    expect(s.upcoming.single.n, 2);
    expect(s.balancePaise, 100000);
  });

  testWidgets('statement screen shows the ledger and upcoming dues in rupees', (tester) async {
    final repo = _FakeStatements(LoanStatement.fromJson(_statementJson));
    await tester.pumpWidget(_app(const StatementScreen(loanId: 'ln_1'), [statementRepositoryProvider.overrideWithValue(repo)]));
    await tester.pumpAndSettle();
    expect(find.text('Loan paid out'), findsOneWidget);
    expect(find.textContaining('Instalment 2'), findsOneWidget);
    expect(find.textContaining('₹'), findsWidgets);
  });
}
