import 'package:admin/features/analytics/data/analytics_repository.dart';
import 'package:admin/features/analytics/domain/analytics_models.dart';
import 'package:admin/features/analytics/presentation/analytics_screen.dart';
import 'package:admin/features/catalog/domain/catalog_models.dart';
import 'package:admin/features/catalog/presentation/catalog_providers.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/viewport.dart';

Map<String, dynamic> _json({bool empty = false}) => {
      'range': {'from': '2026-11-05', 'to': '2026-12-04', 'days': 30},
      'bucket': 'day',
      'out': {
        'loansDisbursed': empty ? 0 : 2, 'principalPaise': empty ? 0 : 2000000, 'netPaidPaise': empty ? 0 : 1890000, 'chargesPaise': empty ? 0 : 110000, 'avgTicketPaise': empty ? 0 : 1000000,
        'previous': {'loansDisbursed': 1, 'principalPaise': 1000000, 'netPaidPaise': 945000, 'chargesPaise': 55000, 'avgTicketPaise': 1000000},
      },
      'in': {
        'collectedPaise': empty ? 0 : 300000, 'payments': empty ? 0 : 3, 'byChannel': empty ? {} : {'cash': 200000, 'online': 100000}, 'interestPaise': empty ? 0 : 69231, 'principalPaise': empty ? 0 : 230769,
        'previous': {'collectedPaise': 0, 'payments': 0, 'byChannel': {}, 'interestPaise': 0, 'principalPaise': 0},
      },
      'dues': {'duePaise': empty ? 0 : 400000, 'paidPaise': empty ? 0 : 300000, 'efficiencyBps': empty ? null : 7500},
      'book': {'activeLoans': 2, 'outstandingPaise': 2300000, 'overdueLoans': 1, 'overdueOutstandingPaise': 1300000, 'parBps': 5652, 'upcoming7Paise': 216667, 'upcoming30Paise': 433334},
      'series': [
        {'start': '2026-12-03', 'netPaidPaise': empty ? 0 : 945000, 'collectedPaise': 0},
        {'start': '2026-12-04', 'netPaidPaise': empty ? 0 : 945000, 'collectedPaise': empty ? 0 : 300000},
      ],
      'byProduct': empty ? [] : [
        {'productId': 'lp_${'a' * 24}', 'title': 'Salary Advance', 'loansDisbursed': 2, 'netPaidPaise': 1890000, 'collectedPaise': 300000, 'outstandingPaise': 2300000},
      ],
    };

class _FakeAnalytics implements AnalyticsRepository {
  _FakeAnalytics({this.empty = false});
  final bool empty;
  final calls = <String>[];

  @override
  Future<AnalyticsOverview> overview({required String from, required String to, String? productId}) async {
    calls.add('$from..$to:${productId ?? 'all'}');
    return AnalyticsOverview.fromJson(_json(empty: empty));
  }
}

final _product = LoanProduct.fromJson({
  'productId': 'lp_${'a' * 24}', 'title': 'Salary Advance', 'description': 'd', 'status': 'live', 'minAmountPaise': 1000000, 'maxAmountPaise': 10000000,
  'amountStepPaise': 500000, 'tiers': [{'tenureMonths': 6, 'flatRateBps': 3000}], 'frequencies': ['monthly'], 'chargeCodes': [], 'version': 1,
});

Future<void> _pump(WidgetTester tester, _FakeAnalytics repo, {Size size = const Size(1200, 2600)}) async {
  applyViewport(tester, size);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      analyticsRepositoryProvider.overrideWithValue(repo),
      productsProvider.overrideWith((ref) async => [_product]),
    ],
    child: MaterialApp(home: Scaffold(body: AnalyticsScreen(today: DateTime(2026, 12, 4)))),
  ));
  await tester.pumpAndSettle();
}

void main() {
  group('analytics models', () {
    test('presets give inclusive India-date ranges', () {
      final today = DateTime(2026, 12, 4);
      String r(AnalyticsPreset p) => '${isoDay(p.range(today).from)}..${isoDay(p.range(today).to)}';
      expect(r(AnalyticsPreset.today), '2026-12-04..2026-12-04');
      expect(r(AnalyticsPreset.last7), '2026-11-28..2026-12-04');
      expect(r(AnalyticsPreset.last30), '2026-11-05..2026-12-04');
      expect(r(AnalyticsPreset.thisMonth), '2026-12-01..2026-12-04');
      expect(r(AnalyticsPreset.lastMonth), '2026-11-01..2026-11-30');
      expect(r(AnalyticsPreset.last12Months), '2025-12-05..2026-12-04');
      expect(isoDay(AnalyticsPreset.lastMonth.range(DateTime(2027, 1, 15)).from),'2026-12-01', reason: 'across a year end');
    });

    test('parses the server answer; net cash flow and change vs the previous period', () {
      final o = AnalyticsOverview.fromJson(_json());
      expect([o.out.netPaidPaise, o.outPrevious.netPaidPaise, o.moneyIn.collectedPaise, o.efficiencyBps, o.series.length, o.byProduct.single.title], [1890000, 945000, 300000, 7500, 2, 'Salary Advance']);
      expect(o.moneyIn.byChannel, {'cash': 200000, 'online': 100000});
      expect(o.netCashFlowPaise, 300000 - 1890000);
      expect(changePercent(1890000, 945000), 100);
      expect(changePercent(5, 0), isNull);
      expect(AnalyticsOverview.fromJson(const {}).efficiencyBps, isNull, reason: 'a missing field is not a crash');
    });

    test('short rupee labels for chart axes', () {
      expect([shortRupees(95000), shortRupees(1250000), shortRupees(34000000), shortRupees(1200000000)], ['₹950', '₹12.5K', '₹3.4L', '₹1.2Cr']);
    });
  });

  group('analytics screen', () {
    testWidgets('last 30 days by default: tiles, chart, channel split, product table', (tester) async {
      final repo = _FakeAnalytics();
      await _pump(tester, repo);
      expect(repo.calls, ['2026-11-05..2026-12-04:all']);
      for (final t in ['PAID TO CUSTOMERS', 'COLLECTED', 'COLLECTION EFFICIENCY', 'NET CASH FLOW', 'OUTSTANDING BOOK', 'OVERDUE · PAR']) {
        expect(find.text(t), findsOneWidget);
      }
      expect(find.text('₹18,900'), findsWidgets);
      expect(find.text('75%'), findsOneWidget);
      expect(find.text('▲ 100%'), findsOneWidget, reason: 'paid out doubled vs the previous 30 days');
      expect(find.text('−₹15,900'), findsOneWidget, reason: 'more paid out than collected');
      expect(find.byType(BarChart), findsOneWidget);
      expect(find.byType(PieChart), findsOneWidget);
      expect(find.textContaining('Agent cash · 67%'), findsOneWidget);
      expect(find.text('Salary Advance'), findsWidgets);
      expect(find.byType(DataTable), findsOneWidget);
    });

    testWidgets('changing the period or the product asks again', (tester) async {
      final repo = _FakeAnalytics();
      await _pump(tester, repo);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Today'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Last month'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String?>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Salary Advance').last);
      await tester.pumpAndSettle();
      expect(repo.calls, ['2026-11-05..2026-12-04:all', '2026-12-04..2026-12-04:all', '2026-11-01..2026-11-30:all', '2026-11-01..2026-11-30:lp_${'a' * 24}']);
    });

    testWidgets('a quiet period says so instead of drawing empty charts; fits a phone', (tester) async {
      await _pump(tester, _FakeAnalytics(empty: true), size: const Size(390, 3000));
      expect(find.text('No money moved in this period.'), findsOneWidget);
      expect(find.text('No payments in this period.'), findsOneWidget);
      expect(find.text('No loans in this period.'), findsOneWidget);
      expect(find.text('—'), findsOneWidget, reason: 'no efficiency without dues');
      expect(find.byType(BarChart), findsNothing);
      expect(tester.takeException(), isNull);
    });

    overflowSweep('analytics with data', (t) => _pump(t, _FakeAnalytics()));
    overflowSweep('analytics, quiet period', (t) => _pump(t, _FakeAnalytics(empty: true)));
  });
}
