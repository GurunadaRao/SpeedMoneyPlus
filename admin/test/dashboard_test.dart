import 'package:admin/features/auth/domain/admin_auth_repository.dart';
import 'package:admin/features/auth/presentation/auth_providers.dart';
import 'package:admin/features/console/domain/console_models.dart';
import 'package:admin/features/console/domain/console_repository.dart';
import 'package:admin/features/console/presentation/console_providers.dart';
import 'package:admin/features/console/presentation/screens/overview_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'support/viewport.dart';

const _kpiJson = {
  'portfolio': {'activeLoans': 3, 'disbursedPaise': 10000000, 'outstandingPaise': 7500000, 'collectedPaise': 2500000, 'overdueLoans': 1, 'overdueOutstandingPaise': 1500000, 'parBps': 2000},
  'today': {'newApplications': 4, 'payments': 2, 'collectedPaise': 600000},
  'field': {'activeAgents': 2, 'cashInHandPaise': 150000, 'pendingHandovers': 1},
  'recentPayments': [
    {'paymentId': 'pay_1', 'loanId': 'ln_1', 'amountPaise': 300000, 'channel': 'upi', 'receiptNo': 'RCPT-1', 'at': '2026-12-03T05:00:00.000Z'},
    'garbage',
  ],
};

class _FakeConsole implements ConsoleRepository {
  @override
  Future<AdminOverview> overview() async => AdminOverview.fromJson({'awaitingReview': 5, 'bankToVerify': 2, 'readyForPayout': 1, 'overdue': 1});
  @override
  Future<AdminKpis> kpis() async => AdminKpis.fromJson(Map<String, dynamic>.from(_kpiJson));
  @override
  Future<NotificationFeed> notifications() async => throw UnimplementedError();
  @override
  Future<void> markRead({List<String>? ids, bool all = false}) async {}
}

void main() {
  test('KPI parsing tolerates junk and computes recovery', () {
    final k = AdminKpis.fromJson(Map<String, dynamic>.from(_kpiJson));
    expect(k.outstandingPaise, 7500000);
    expect(k.recentPayments.single.receiptNo, 'RCPT-1'); // the junk entry is skipped
    expect(k.recoveryPercent, 25);
    expect(AdminKpis.fromJson({}).recoveryPercent, 0); // nothing lent yet: no division by zero
  });

  Future<void> pump(WidgetTester t, String role) async {
    applyViewport(t, const Size(1200, 2400));
    await t.pumpWidget(ProviderScope(
      overrides: [
        consoleRepositoryProvider.overrideWithValue(_FakeConsole()),
        adminProfileProvider.overrideWith((ref) async => AdminProfile(adminId: 'a', email: 'a@x.in', name: 'Asha', role: role)),
      ],
      child: const MaterialApp(home: Scaffold(body: OverviewScreen())),
    ));
    await t.pumpAndSettle();
  }

  testWidgets('an admin sees money figures, work queues and the repayment stream', (t) async {
    await pump(t, 'admin');
    expect(find.text('Financial Flow & Collections'), findsOneWidget);
    expect(find.text('₹75,000'), findsOneWidget); // outstanding
    expect(find.text('25.0%'), findsOneWidget); // collection efficiency
    expect(find.text('Awaiting review'), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
    expect(find.text('RCPT-1'), findsOneWidget);
  });

  // Every staff role holds reports.read today; an unknown role holds nothing.
  testWidgets('a role without reports.read sees the work queues but no money figures', (t) async {
    await pump(t, 'unknown_role');
    expect(find.text('Awaiting review'), findsOneWidget);
    expect(find.text('Collection Efficiency'), findsNothing);
    expect(find.text('Live Repayment Stream'), findsNothing);
  });

  group('no overflow on phones and tablets', () {
    overflowSweep('dashboard', (t) async {
      await pump(t, 'admin');
    });
  });
}
