import 'package:admin/features/accounting/domain/accounting_models.dart';
import 'package:admin/features/accounting/presentation/accounting_providers.dart';
import 'package:admin/features/accounting/presentation/screens/accounting_screen.dart';
import 'package:admin/features/agent_performance/domain/agent_performance_models.dart';
import 'package:admin/features/agent_performance/presentation/agent_performance_providers.dart';
import 'package:admin/features/agent_performance/presentation/screens/agent_performance_screen.dart';
import 'package:admin/features/audit/domain/audit_models.dart';
import 'package:admin/features/audit/presentation/audit_providers.dart';
import 'package:admin/features/audit/presentation/screens/audit_screen.dart';
import 'package:admin/features/auth/domain/admin_auth_repository.dart';
import 'package:admin/features/auth/presentation/auth_providers.dart';
import 'package:admin/features/config/domain/config_models.dart';
import 'package:admin/features/config/presentation/config_providers.dart';
import 'package:admin/features/config/presentation/screens/config_screen.dart';
import 'package:admin/features/ops_common/ops_common.dart';
import 'package:admin/features/risk/domain/risk_models.dart';
import 'package:admin/features/risk/presentation/risk_providers.dart';
import 'package:admin/features/risk/presentation/screens/risk_screens.dart';
import 'package:admin/features/security/domain/security_models.dart';
import 'package:admin/features/security/presentation/screens/security_screens.dart';
import 'package:admin/features/security/presentation/security_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import '../../support/viewport.dart';

AdminProfile _me(String role) => AdminProfile(adminId: 'a1', email: 'a@x.in', name: 'A', role: role);

Future<void> _pump(WidgetTester tester, Widget screen, List<Override> overrides, {String role = 'super_admin'}) async {
  applyViewport(tester, const Size(1200, 1600));
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(ProviderScope(
    overrides: [adminProfileProvider.overrideWith((ref) async => _me(role)), ...overrides],
    child: MaterialApp(home: Scaffold(body: screen)),
  ));
  await tester.pumpAndSettle();
}

class _FakeRisk implements RiskRepository {
  final removed = <String>[];
  final watch = [const WatchEntry(fp: 'ab', kind: 'pan', action: 'block', reason: 'Known fraud ring', tail: '…1234')];
  final chargebackList = [const Chargeback(id: 'chb_1', paymentId: 'pay_1', loanId: 'ln_1', status: 'open', reason: 'Customer disputed', reference: 'BNK123')];
  final resolved = <String>[];

  @override
  Future<RiskAssessment?> assessment(String loanId) async => loanId == 'none'
      ? null
      : const RiskAssessment(loanId: 'ln_1', score: 70, band: 'high', block: true, signals: [RiskSignal(code: 'duplicate_pan', weight: 40, detail: null), RiskSignal(code: 'watchlist_block', weight: 100)]);
  @override
  Future<RiskAssessment> runAssessment(String loanId) async => (await assessment(loanId))!;
  @override
  Future<List<WatchEntry>> watchlist({bool active = true}) async => watch;
  @override
  Future<void> addWatch({required String kind, required String value, required String action, required String reason}) async {}
  @override
  Future<void> removeWatch(String fp, String reason) async => removed.add(fp);
  @override
  Future<List<Chargeback>> chargebacks({String? status}) async => chargebackList;
  @override
  Future<void> openChargeback(String paymentId, {required String reason, required String reference}) async {}
  @override
  Future<void> resolveChargeback(String id, {required String outcome, String? note}) async => resolved.add('$id:$outcome');
}

class _FakeAccounting implements AccountingRepository {
  @override
  Future<TrialBalance> trialBalance(String? date) async => const TrialBalance(
        date: '2026-12-01',
        lines: [TrialLine(code: '1100', name: 'Cash', debitPaise: 150000, creditPaise: 0), TrialLine(code: '3000', name: 'Capital', debitPaise: 0, creditPaise: 150000)],
        totalDebitPaise: 150000,
        totalCreditPaise: 150000,
      );
  @override
  Future<ProfitAndLoss> pnl({String? from, String? to}) async =>
      const ProfitAndLoss(from: '2026-12-01', to: '2026-12-01', income: [], expenses: [], totalIncomePaise: 0, totalExpensesPaise: 0, netProfitPaise: 0);
  @override
  Future<BalanceSheet> balanceSheet(String? date) async =>
      const BalanceSheet(date: '2026-12-01', assets: [], liabilities: [], equity: [], totalAssetsPaise: 0, totalLiabilitiesAndEquityPaise: 0);
  @override
  Future<InvestorReport> investorReport(String? date) async => const InvestorReport(
        date: '2026-12-01', aumPaise: 0, activeLoans: 0, disbursedPaise: 0, collectedPaise: 0, collectionEfficiencyBps: 0,
        par30Bps: 0, par60Bps: 0, par90Bps: 0, grossNpaBps: 0, provisionPaise: 0, provisionCoverageBps: 0, writtenOffPaise: 0,
      );
  @override
  Future<void> runSnapshot({String? date}) async {}
  @override
  Future<String> npaRegisterCsv() async => 'loanId\nln_1';
  @override
  Future<String> loanBookCsv() async => 'loanId';
}

class _FakeConfig implements ConfigRepository {
  final flagCalls = <String>[];
  @override
  Future<AppConfigState> config() async => const AppConfigState(flags: {'maintenance': false}, minVersions: {'customer': '1.2.0'});
  @override
  Future<LendingPolicy> lendingPolicy() async =>
      const LendingPolicy(lateFeeEnabled: false, graceDays: 5, flatPaise: 25000, capPaise: 50000, prepaymentEnabled: true, rebateBps: 5000, feeBps: 0);
  @override
  Future<List<JobState>> jobs() async => const [JobState(name: 'accountingSnapshot', state: 'healthy')];
  @override
  Future<void> setFlag(String name, {required bool enabled, required String reason}) async => flagCalls.add('$name:$enabled:$reason');
  @override
  Future<void> setMinVersion(String app, String version, String reason) async {}
  @override
  Future<void> setOfficer(OfficerInfo officer, String reason) async {}
  @override
  Future<void> setLateFee({required bool enabled, required int graceDays, required int flatPaise, required int capPaise, required String reason}) async {}
  final emiSaves = <String>[];
  @override
  Future<void> setEmiDates({required int monthlyDay, required List<int> biweeklyDays, required String reason}) async => emiSaves.add('$monthlyDay:${biweeklyDays.join(',')}:$reason');
}

class _FakeAudit implements AuditRepository {
  @override
  Future<AuditPage> page(AuditFilter filter, {int? cursor}) async =>
      AuditPage(events: [const AuditEvent(id: 'e1', type: 'config_flag_set', uid: 'a1', meta: {'name': 'maintenance'})]);
  @override
  Future<String> csv(AuditFilter filter) async => 'at,type';
}

class _FakeSecurity implements SecurityRepository {
  final resets = <String>[];
  bool enabled = false;
  @override
  Future<TwoFactorStatus> status() async => TwoFactorStatus(enabled: enabled, recoveryCodesLeft: 8);
  @override
  Future<TwoFactorSetup> setup() async => const TwoFactorSetup(secret: 'JBSWY3DPEHPK3PXP', otpauthUri: 'otpauth://totp/x');
  @override
  Future<List<String>> enable(String code) async {
    enabled = true;
    return ['AAAA-1111', 'BBBB-2222'];
  }

  @override
  Future<void> disable({String? code, String? recoveryCode}) async => enabled = false;
  @override
  Future<List<StaffMember>> staff() async => const [StaffMember(id: 'adm_2', email: 'b@x.in', name: 'Bee', role: 'admin', status: 'active')];
  @override
  Future<void> resetTwoFactor(String adminId, String reason) async => resets.add('$adminId:$reason');
}

class _FakeAgents implements AgentPerformanceRepository {
  final targets = <String>[];
  @override
  Future<List<AgentRef>> agents() async => const [AgentRef(id: 'ag_1', name: 'Ravi')];
  @override
  Future<AgentPerformance> performance(String agentId, String month) async =>
      AgentPerformance(agentId: agentId, month: month, collectedPaise: 250000, visits: 12, promisesMade: 4, promisesKept: 3, promisesBroken: 1, promisesOpen: 0, promiseKeptPct: 75);
  @override
  Future<void> setTarget(String agentId, {required String month, required int collectionPaise, required int visits}) async => targets.add('$agentId:$month:$collectionPaise:$visits');
}

void main() {
  test('permissions: config and staff are super_admin only; support reads only', () {
    expect(opsCan('super_admin', OpsPermission.configManage), isTrue);
    expect(opsCan('admin', OpsPermission.configManage), isFalse);
    expect(opsCan('admin', OpsPermission.riskManage), isTrue);
    expect(opsCan('underwriter', OpsPermission.riskManage), isFalse);
    expect(opsCan('support', OpsPermission.accountingRead), isFalse);
    expect(opsCan(null, OpsPermission.loansRead), isFalse);
  });

  test('model parsing: assessment, investor report, performance', () {
    final a = RiskAssessment.fromJson({'loanId': 'ln_1', 'score': 40, 'band': 'medium', 'block': false, 'signals': [{'code': 'velocity', 'weight': 20}], 'bureau': {'score': 640}});
    expect(a.signals.single.label, 'Many applications recently');
    expect(a.score, 40); // the bureau's own number is not shown to staff (no real bureau connected yet)
    final r = InvestorReport.fromJson({'aumPaise': 100, 'parBps': {'par30': 250}, 'grossNpaBps': 90});
    expect(r.par30Bps, 250);
    final p = AgentPerformance.fromJson({'agentId': 'ag_1', 'month': '2026-12', 'promises': {'made': 2, 'kept': 1}, 'target': {'collectionPaise': 500, 'visits': 3, 'collectionPct': 20}});
    expect(p.promisesKept, 1);
    expect(p.target!.collectionPct, 20);
    expect(const AuditFilter(type: 'a', uid: 'b').toQuery(), {'type': 'a'}); // server refuses type + actor together
  });

  testWidgets('risk panel lists signals and shows the blocked notice', (tester) async {
    await _pump(tester, const LoanRiskPanel(loanId: 'ln_1'), [riskRepositoryProvider.overrideWithValue(_FakeRisk())]);
    expect(find.text('High risk'), findsOneWidget);
    expect(find.text('PAN used on another customer'), findsOneWidget);
    expect(find.textContaining('Blocked'), findsOneWidget);
  });

  testWidgets('watchlist removal asks for a reason and calls the server', (tester) async {
    final repo = _FakeRisk();
    await _pump(tester, const WatchlistScreen(), [riskRepositoryProvider.overrideWithValue(repo)]);
    expect(find.textContaining('…1234'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove from watchlist'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'No longer relevant');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(repo.removed, ['ab']);
  });

  testWidgets('watchlist is read-only for an underwriter', (tester) async {
    await _pump(tester, const WatchlistScreen(), [riskRepositoryProvider.overrideWithValue(_FakeRisk())], role: 'underwriter');
    expect(find.byTooltip('Remove from watchlist'), findsNothing);
    expect(find.text('Add entry'), findsNothing);
  });

  testWidgets('chargeback can be marked won', (tester) async {
    final repo = _FakeRisk();
    await _pump(tester, const ChargebacksScreen(), [riskRepositoryProvider.overrideWithValue(repo)]);
    await tester.tap(find.text('Won').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Bank sided with us');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(repo.resolved, ['chb_1:won']);
  });

  testWidgets('accounting shows a balanced trial balance in rupees', (tester) async {
    await _pump(tester, const AccountingScreen(), [accountingRepositoryProvider.overrideWithValue(_FakeAccounting())]);
    expect(find.text('Balanced'), findsOneWidget);
    expect(find.text('₹1,500'), findsWidgets);
  });

  testWidgets('config flag toggle needs a reason', (tester) async {
    final repo = _FakeConfig();
    await _pump(tester, const ConfigScreen(), [configRepositoryProvider.overrideWithValue(repo)]);
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Planned maintenance');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(repo.flagCalls, ['maintenance:true:Planned maintenance']);
  });

  test('EMI dates follow the server rules', () {
    expect(emiDatesError(monthlyDay: 5, first: 5, second: 20), isNull);
    expect(emiDatesError(monthlyDay: 28, first: 1, second: 15), isNull);
    expect(emiDatesError(monthlyDay: 0, first: 5, second: 20), contains('between 1 and 28'));
    expect(emiDatesError(monthlyDay: 29, first: 5, second: 20), contains('between 1 and 28'));
    expect(emiDatesError(monthlyDay: 5, first: 20, second: 5), contains('earlier day first'));
    expect(emiDatesError(monthlyDay: 5, first: 5, second: 8), contains('10 to 18 days apart'));
    expect(emiDatesError(monthlyDay: null, first: 5, second: 20), isNotNull);
    expect(LendingPolicy.fromJson({'emiDates': {'monthlyDay': 15, 'biweeklyDays': [1, 16]}}).biweeklyEmiDays, [1, 16]);
    expect(LendingPolicy.fromJson(const {}).monthlyEmiDay, 5, reason: 'default when the server has none');
  });

  testWidgets('config: EMI dates shown and saved with a reason', (tester) async {
    final repo = _FakeConfig();
    await _pump(tester, const ConfigScreen(), [configRepositoryProvider.overrideWithValue(repo)]);
    expect(find.text('the 5th of every month'), findsOneWidget);
    expect(find.text('the 5th and 20th'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Edit').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Monthly loans: EMI day (1–28)'), '15');
    await tester.enterText(find.widgetWithText(TextField, 'Second day'), '8');
    await tester.pump();
    expect(find.textContaining('10 to 18 days apart'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save')).onPressed, isNull);
    await tester.enterText(find.widgetWithText(TextField, 'Second day'), '20');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'EMI on the 15th from January');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(repo.emiSaves, ['15:5,20:EMI on the 15th from January']);
  });

  testWidgets('audit trail lists events', (tester) async {
    await _pump(tester, const AuditScreen(), [auditRepositoryProvider.overrideWithValue(_FakeAudit())]);
    expect(find.text('config_flag_set'), findsOneWidget);
  });

  testWidgets('two-factor setup shows the key then recovery codes once enabled', (tester) async {
    final repo = _FakeSecurity();
    await _pump(tester, const TwoFactorScreen(), [securityRepositoryProvider.overrideWithValue(repo)]);
    await tester.tap(find.text('Set up'));
    await tester.pumpAndSettle();
    expect(find.text('JBSWY3DPEHPK3PXP'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '123456');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Turn on'));
    await tester.pumpAndSettle();
    expect(find.textContaining('AAAA-1111'), findsOneWidget);
  });

  testWidgets('staff 2FA reset sends the reason', (tester) async {
    final repo = _FakeSecurity();
    await _pump(tester, const StaffSecurityScreen(), [securityRepositoryProvider.overrideWithValue(repo)]);
    await tester.tap(find.text('Reset 2FA'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Lost phone');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();
    expect(repo.resets, ['adm_2:Lost phone']);
  });

  testWidgets('agent performance shows month figures and saves a target', (tester) async {
    final repo = _FakeAgents();
    await _pump(tester, const AgentPerformanceScreen(), [agentPerformanceRepositoryProvider.overrideWithValue(repo)]);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ravi').last);
    await tester.pumpAndSettle();
    expect(find.text('₹2,500'), findsOneWidget);
    await tester.tap(find.text('Set target'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Collection target (₹)'), '10000');
    await tester.enterText(find.widgetWithText(TextField, 'Visits target'), '40');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(repo.targets.single, endsWith(':1000000:40'));
  });

  group('no overflow on phones and tablets', () {
    overflowSweep('risk, accounting, config, audit, security, performance', (t) async {
      await _pump(t, const LoanRiskPanel(loanId: 'ln_1'), [riskRepositoryProvider.overrideWithValue(_FakeRisk())]);
      await _pump(t, const WatchlistScreen(), [riskRepositoryProvider.overrideWithValue(_FakeRisk())]);
      await _pump(t, const ChargebacksScreen(), [riskRepositoryProvider.overrideWithValue(_FakeRisk())]);
      await _pump(t, const AccountingScreen(), [accountingRepositoryProvider.overrideWithValue(_FakeAccounting())]);
      await _pump(t, const ConfigScreen(), [configRepositoryProvider.overrideWithValue(_FakeConfig())]);
      await _pump(t, const AuditScreen(), [auditRepositoryProvider.overrideWithValue(_FakeAudit())]);
      await _pump(t, const TwoFactorScreen(), [securityRepositoryProvider.overrideWithValue(_FakeSecurity())]);
      await _pump(t, const StaffSecurityScreen(), [securityRepositoryProvider.overrideWithValue(_FakeSecurity())]);
      await _pump(t, const AgentPerformanceScreen(), [agentPerformanceRepositoryProvider.overrideWithValue(_FakeAgents())]);
    });
  });
}
