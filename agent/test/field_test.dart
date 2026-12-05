import 'dart:convert';

import 'package:agent/core/network/api_client.dart';
import 'package:agent/core/router/app_router.dart';
import 'package:agent/core/shell/agent_shell.dart';
import 'package:agent/features/field/domain/collect_plan.dart';
import 'package:agent/features/field/domain/field_models.dart';
import 'package:agent/features/field/domain/field_repositories.dart';
import 'package:agent/features/field/domain/online_checkout.dart';
import 'package:agent/features/field/presentation/field_providers.dart';
import 'package:agent/features/field/presentation/screens/account_screens.dart';
import 'package:agent/features/field/presentation/screens/collect_screen.dart';
import 'package:agent/features/field/presentation/screens/home_screen.dart';
import 'package:agent/features/field/presentation/screens/loan_screens.dart';
import 'package:agent/features/field/presentation/screens/visit_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

/// One in-memory fake for every field repository, recording what the screens send.
class FieldFake implements FieldRepository, PerformanceRepository, CollectionRepository {
  final visitKeys = <String>[];
  final visits = <VisitDraft>[];
  final collections = <CollectionDraft>[];
  final handoverAmounts = <int>[];
  bool failNextVisit = false;

  @override
  Future<Portfolio> portfolio() async => const Portfolio(cashInHandPaise: 1250000, loans: [
        PortfolioLoan(loanId: 'ln_1', borrowerName: 'Asha Rao', phoneMasked: '98••••••10', outstandingPaise: 500000, nextDueDate: '2026-12-05', overdue: true),
      ]);
  AgentLoan loanValue = sampleLoan();
  Object? collectError;

  @override
  Future<AgentLoan> loan(String loanId) async => loanValue;
  @override
  Future<ContactHistory> history(String loanId) async => const ContactHistory(visits: [], promises: []);
  @override
  Future<FollowUps> followUps() async => const FollowUps(date: '2026-12-02', promises: [Promise(promiseId: 'p1', loanId: 'ln_1', amountPaise: 200000, promiseDate: '2026-12-02', status: 'open')], followUps: []);
  @override
  Future<Visit> logVisit(VisitDraft draft, {required String idempotencyKey}) async {
    visitKeys.add(idempotencyKey);
    if (failNextVisit) {
      failNextVisit = false;
      throw ApiException(0, 'NETWORK');
    }
    visits.add(draft);
    return Visit(visitId: 'vis_1', loanId: draft.loanId, outcome: draft.outcome);
  }

  @override
  Future<Performance> performance({String? month}) async => Performance.fromJson({
        'month': '2026-12',
        'collectedPaise': 300000,
        'visits': 4,
        'promises': {'made': 2, 'kept': 1, 'broken': 0, 'open': 1},
        'promiseKeptPct': 100,
        'target': {'collectionPaise': 1000000, 'visits': 20, 'collectionPct': 30, 'visitsPct': 20},
      });

  @override
  Future<Collection> collect(CollectionDraft draft, {required String idempotencyKey}) async {
    if (collectError != null) throw collectError!;
    collections.add(draft);
    final hasOnline = draft.onlinePaise > 0;
    return Collection(
      collectionId: 'col_1',
      loanId: draft.loanId,
      status: hasOnline ? 'awaiting_online' : 'completed',
      cashPaise: draft.cashPaise,
      onlinePaise: draft.onlinePaise,
      receiptNo: draft.cashPaise > 0 ? 'RCP-1' : null,
      online: hasOnline ? OnlineCollection(mode: 'checkout', orderId: 'ord_1', gatewayOrderId: 'order_RZP1', keyId: 'rzp_test_key', amountPaise: draft.onlinePaise) : null,
      outstandingPaise: 300000,
    );
  }

  int refreshes = 0;
  bool paidAfterRefresh = true;

  @override
  Future<Collection> collection(String collectionId) async {
    refreshes++;
    final last = collections.last;
    final paid = paidAfterRefresh;
    return Collection(
      collectionId: collectionId,
      loanId: last.loanId,
      status: paid ? 'completed' : 'awaiting_online',
      cashPaise: last.cashPaise,
      onlinePaise: last.onlinePaise,
      receiptNo: last.cashPaise > 0 ? 'RCP-1' : null,
      online: OnlineCollection(mode: 'checkout', orderId: 'ord_1', gatewayOrderId: 'order_RZP1', keyId: 'rzp_test_key', amountPaise: last.onlinePaise),
      outstandingPaise: paid ? 200000 : 300000,
    );
  }
  @override
  Future<List<Handover>> handovers() async => const [Handover(handoverId: 'hov_1', amountPaise: 500000, status: 'submitted')];
  @override
  Future<Handover> submitHandover(int amountPaise, {String? note}) async {
    handoverAmounts.add(amountPaise);
    return Handover(handoverId: 'hov_2', amountPaise: amountPaise, status: 'submitted');
  }
}

/// Two ₹1,000 EMIs (or just the first with [last]), nothing paid yet.
AgentLoan sampleLoan({bool last = false, Object? address, String name = 'Asha Rao'}) => AgentLoan.fromJson({
      'loanId': 'ln_1',
      'summary': {'outstandingPaise': last ? 100000 : 200000},
      'borrower': {'name': name, 'phone': '+919800000010', 'address': address},
      'installments': [
        {'n': 1, 'dueDate': '2026-12-05', 'duePaise': 100000, 'paidPaise': 0},
        if (!last) {'n': 2, 'dueDate': '2027-01-05', 'duePaise': 100000, 'paidPaise': 0},
      ],
    });

Future<void> _record(WidgetTester tester) async {
  await tester.tap(find.text('Record collection'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Record'));
  await tester.pumpAndSettle();
}

/// Stands in for Razorpay: records what was opened and returns [result] (or throws [error]).
class FakeCheckout implements OnlineCheckout {
  bool result = true;
  Object? error;
  final opened = <({String keyId, String gatewayOrderId, int amountPaise})>[];

  @override
  Future<bool> open({required String keyId, required String gatewayOrderId, required int amountPaise, required String description}) async {
    opened.add((keyId: keyId, gatewayOrderId: gatewayOrderId, amountPaise: amountPaise));
    if (error != null) throw error!;
    return result;
  }
}

List<Override> fakeOverrides(FieldFake f, [FakeCheckout? checkout]) => [
      onlineCheckoutProvider.overrideWithValue(checkout ?? FakeCheckout()),
      fieldRepositoryProvider.overrideWithValue(f),
      performanceRepositoryProvider.overrideWithValue(f),
      collectionRepositoryProvider.overrideWithValue(f),
    ];

Widget _app(Widget child, FieldFake f) => ProviderScope(overrides: fakeOverrides(f), child: MaterialApp(home: Scaffold(body: child)));

/// Pumps a home page and opens [screen] from it, so `context.pop()` has somewhere to go.
Future<void> _open(WidgetTester tester, Widget screen, FieldFake f, [FakeCheckout? checkout]) async {
  final router = GoRouter(routes: [
    GoRoute(path: '/', builder: (context, _) => Scaffold(body: TextButton(onPressed: () => context.push('/screen'), child: const Text('open')))),
    GoRoute(path: '/screen', builder: (_, _) => screen),
  ]);
  await tester.pumpWidget(ProviderScope(overrides: fakeOverrides(f, checkout), child: MaterialApp.router(routerConfig: router)));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  test('models read the server shapes', () {
    final loan = AgentLoan.fromJson({
      'loanId': 'ln_1',
      'product': {'title': 'Gold Loan'},
      'terms': {'principalPaise': 5000000, 'tenureMonths': 6},
      'summary': {'outstandingPaise': 400000, 'paidPaise': 100000, 'overdue': true, 'nextDueDate': '2026-12-05'},
      'borrower': {'name': 'Asha', 'phone': '+919800000010'},
      'nominee': {'name': 'Ravi', 'phone': '+919800000011'},
      'installments': [
        {'n': 1, 'dueDate': '2026-12-05', 'duePaise': 100000, 'paidPaise': 100000},
      ],
      'payments': const [],
    });
    expect(loan.overdue, isTrue);
    expect(loan.instalments.single.settled, isTrue);
    expect(loan.nomineePhone, '+919800000011');
  });

  test('a promised visit sends the promise, others do not', () {
    const promised = VisitDraft(loanId: 'ln_1', outcome: VisitOutcome.metPromised, promiseAmountPaise: 200000, promiseDate: '2026-12-09');
    expect(promised.toJson()['promiseAmountPaise'], 200000);
    const missed = VisitDraft(loanId: 'ln_1', outcome: VisitOutcome.notHome, note: '');
    expect(missed.toJson().containsKey('promiseDate'), isFalse);
    expect(missed.toJson().containsKey('note'), isFalse);
  });

  test('collections ask for Razorpay checkout for the online part', () {
    expect(const CollectionDraft(loanId: 'ln_1', cashPaise: 100, onlinePaise: 200, carryForward: true).toJson()['onlineMode'], 'checkout');
  });

  test('ApiClient maps server error codes and sends the idempotency key', () async {
    late http.Request seen;
    final client = ApiClient(
      baseUrl: 'http://x',
      tokenProvider: () async => 'tok',
      client: MockClient((req) async {
        seen = req;
        return http.Response(jsonEncode({'error': {'code': 'EXCEEDS_CASH_IN_HAND'}}), 422);
      }),
    );
    await expectLater(
      client.post('/api/agent/handovers', body: {'amountPaise': 1}, idempotencyKey: 'k1'),
      throwsA(isA<ApiException>().having((e) => e.message, 'message', contains('cash you are holding'))),
    );
    expect(seen.headers['Idempotency-Key'], 'k1');
    expect(seen.headers['Authorization'], 'Bearer tok');
  });

  testWidgets('home shows cash in hand, follow-ups and the month', (tester) async {
    await tester.pumpWidget(_app(const HomeScreen(), FieldFake()));
    await tester.pumpAndSettle();
    expect(find.text('₹12,500'), findsOneWidget);
    expect(find.text('Promises to collect'), findsOneWidget);
    expect(find.text('30% of target'), findsOneWidget);
    expect(find.text('Asha Rao'), findsOneWidget); // overdue → needs attention
    expect(find.textContaining('conduct'), findsNothing);
  });

  test('portfolio: queues by due date, overdue first, and search', () {
    const p = Portfolio(cashInHandPaise: 0, loans: [
      PortfolioLoan(loanId: 'ln_up', borrowerName: 'Uma', phoneMasked: '98••••••01', outstandingPaise: 100, nextDueDate: '2026-12-20'),
      PortfolioLoan(loanId: 'ln_now', borrowerName: 'Tara', phoneMasked: '98••••••02', outstandingPaise: 200, nextDueDate: '2026-12-04'),
      PortfolioLoan(loanId: 'ln_late', borrowerName: 'Lata', phoneMasked: '98••••••03', outstandingPaise: 300, nextDueDate: '2026-11-04', overdue: true),
    ]);
    const today = '2026-12-04';
    expect(p.filter(today: today).map((l) => l.loanId), ['ln_late', 'ln_now', 'ln_up']);
    expect(p.filter(today: today, bucket: DueBucket.dueNow).single.loanId, 'ln_now');
    expect(p.filter(today: today, bucket: DueBucket.upcoming).single.loanId, 'ln_up');
    expect(p.filter(today: today, query: 'TARA').single.loanId, 'ln_now');
    expect(p.filter(today: today, query: 'ln_up').single.loanId, 'ln_up');
    expect(p.outstandingPaise, 600);
  });

  testWidgets('collect queues count each bucket and list the loan with a Collect action', (tester) async {
    await tester.pumpWidget(_app(const CollectQueueScreen(), FieldFake()));
    await tester.pumpAndSettle();
    expect(find.text('Overdue (1)'), findsOneWidget);
    expect(find.text('Due now (0)'), findsOneWidget);
    expect(find.text('Asha Rao'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Collect'), findsOneWidget);
  });

  testWidgets('customers: filter chips and search narrow the list', (tester) async {
    await tester.pumpWidget(_app(const CustomersScreen(), FieldFake()));
    await tester.pumpAndSettle();
    expect(find.text('Asha Rao'), findsOneWidget);
    await tester.tap(find.text('Upcoming (0)'));
    await tester.pumpAndSettle();
    expect(find.text('Asha Rao'), findsNothing);
    await tester.tap(find.text('All (1)'));
    await tester.enterText(find.byType(TextField), 'nobody');
    await tester.pumpAndSettle();
    expect(find.text('All (0)'), findsOneWidget);
    expect(find.text('No customers match.'), findsOneWidget);
  });

  testWidgets('drawer replaces the bottom bar: greets, marks the page and navigates', (tester) async {
    final router = GoRouter(initialLocation: AppRoutes.dashboard, routes: [
      ShellRoute(
        builder: (_, state, child) => AgentShell(location: state.uri.path, child: child),
        routes: [for (final d in agentDestinations) GoRoute(path: d.route, builder: (_, _) => Text('page ${d.label}'))],
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        ...fakeOverrides(FieldFake()),
        agentProfileProvider.overrideWith((ref) async => const AgentProfile(agentId: 'a1', name: 'Ravi Kumar', email: 'ravi@example.in')),
      ],
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Hello, Ravi'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byIcon(Icons.lock_outline), findsNothing);
    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    expect(find.text('ravi@example.in'), findsOneWidget);
    await tester.tap(find.text('Customers'));
    await tester.pumpAndSettle();
    expect(find.text('page Customers'), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'Customers'), findsOneWidget);
    expect(find.byType(NavigationDrawer), findsNothing);
  });

  testWidgets('visit: a promise needs an amount and a date before anything is sent', (tester) async {
    final f = FieldFake();
    await _open(tester, const VisitScreen(loanId: 'ln_1'), f);
    await tester.tap(find.byType(DropdownButtonFormField<VisitOutcome>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Met, customer promised to pay').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save visit'));
    await tester.pumpAndSettle();
    expect(find.text('Enter the amount the customer promised.'), findsOneWidget);
    expect(f.visitKeys, isEmpty);
  });

  testWidgets('visit: a retry after a failure reuses the idempotency key', (tester) async {
    final f = FieldFake()..failNextVisit = true;
    await _open(tester, const VisitScreen(loanId: 'ln_1'), f);
    await tester.tap(find.text('Save visit'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Cannot reach SpeedMoney'), findsOneWidget);
    await tester.tap(find.text('Save visit'));
    await tester.pumpAndSettle();
    expect(f.visitKeys.length, 2);
    expect(f.visitKeys[0], f.visitKeys[1]);
    expect(f.visits.single.outcome, VisitOutcome.metPaid);
    expect(find.text('open'), findsOneWidget); // back on the home page after saving
  });

  group('CollectTarget', () {
    final two = CollectTarget.of(sampleLoan())!;
    final last = CollectTarget.of(sampleLoan(last: true))!;

    test('the current EMI is the oldest one not fully paid', () {
      final l = AgentLoan.fromJson({
        'loanId': 'ln_1',
        'installments': [
          {'n': 1, 'dueDate': '2026-11-05', 'duePaise': 100000, 'paidPaise': 100000},
          {'n': 2, 'dueDate': '2026-12-05', 'duePaise': 100000, 'paidPaise': 30000},
          {'n': 3, 'dueDate': '2027-01-05', 'duePaise': 100000, 'paidPaise': 0},
        ],
      });
      final t = CollectTarget.of(l)!;
      expect(t.current.n, 2);
      expect(t.next!.n, 3);
      expect(t.leftPaise, 70000);
    });

    test('full sends the amount left on the EMI without carry-forward', () {
      final d = two.plan(amount: CollectAmount.full, method: CollectMethod.cash).draft!;
      expect(d.toJson(), {'loanId': 'ln_1', 'cashPaise': 100000, 'onlinePaise': 0, 'carryForward': false, 'onlineMode': 'checkout'});
    });

    test('partial carries forward with every method', () {
      for (final m in CollectMethod.values) {
        final d = two.plan(amount: CollectAmount.partial, method: m, partialPaise: 60000, cashPaise: 20000).draft!;
        expect(d.carryForward, isTrue, reason: m.name);
        expect(d.cashPaise + d.onlinePaise, 60000, reason: m.name);
      }
      expect(two.carryPaise(60000), 40000);
    });

    test('online only sends everything online', () {
      final d = two.plan(amount: CollectAmount.full, method: CollectMethod.online).draft!;
      expect((d.cashPaise, d.onlinePaise), (0, 100000));
    });

    test('both: cash part typed, online is the remainder, both > 0', () {
      final d = two.plan(amount: CollectAmount.full, method: CollectMethod.both, cashPaise: 30000).draft!;
      expect((d.cashPaise, d.onlinePaise), (30000, 70000));
      expect(two.plan(amount: CollectAmount.full, method: CollectMethod.both, cashPaise: 100000).error, contains('cash part'));
      expect(two.plan(amount: CollectAmount.full, method: CollectMethod.both).error, contains('cash part'));
    });

    test('partial must be above zero and below the amount left', () {
      expect(two.plan(amount: CollectAmount.partial, method: CollectMethod.cash, partialPaise: 100000).error, contains('less than ₹1,000'));
      expect(two.plan(amount: CollectAmount.partial, method: CollectMethod.cash, partialPaise: 0).error, isNotNull);
      expect(two.plan(amount: CollectAmount.partial, method: CollectMethod.cash).error, contains('Enter the amount'));
    });

    test('partial is not allowed on the last EMI', () {
      expect(last.canPartial, isFalse);
      expect(last.plan(amount: CollectAmount.partial, method: CollectMethod.cash, partialPaise: 50000).error, contains('last EMI'));
    });

    test('a fully paid loan has nothing to collect', () {
      expect(CollectTarget.of(AgentLoan.fromJson({'loanId': 'x', 'installments': const []})), isNull);
    });
  });

  test('server collection errors read clearly', () {
    expect(ApiException(422, 'OVERPAYMENT').message, 'That is more than the customer owes.');
    expect(ApiException(422, 'NOTHING_TO_CARRY').message, contains('Nothing can move to the next EMI'));
    expect(ApiException(409, 'LOAN_NOT_ACTIVE').message, 'This loan is not active.');
  });

  test('address is read tolerantly', () {
    expect(addressLines({'line1': '12 MG Road', 'line2': null, 'city': 'Pune', 'state': 'MH', 'pincode': 411001}), ['12 MG Road', 'Pune, MH 411001']);
    expect(addressLines(null), isEmpty);
    expect(addressLines('Somewhere'), ['Somewhere']);
  });

  testWidgets('collect: full cash shows the EMI, confirms, sends no carry-forward and shows the receipt', (tester) async {
    final f = FieldFake();
    await _open(tester, const CollectScreen(loanId: 'ln_1'), f);
    expect(find.text('EMI 1'), findsOneWidget);
    expect(find.text('₹2,000'), findsOneWidget); // total outstanding
    await _record(tester);
    final d = f.collections.single;
    expect((d.cashPaise, d.onlinePaise, d.carryForward), (100000, 0, false));
    expect(find.text('RCP-1'), findsOneWidget);
  });

  testWidgets('collect: partial with both methods previews the carry and splits the amount', (tester) async {
    final f = FieldFake();
    await _open(tester, const CollectScreen(loanId: 'ln_1'), f);
    await tester.tap(find.text('Partial'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Amount paid now (₹)'), '600');
    await tester.pump();
    expect(find.text('₹400 will move to the next EMI (due 5 Jan 2027).'), findsOneWidget);
    await tester.tap(find.text('Both'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Cash part (₹)'), '200');
    await tester.pump();
    expect(find.text('₹400'), findsOneWidget); // online remainder
    await tester.tap(find.text('Record collection'));
    await tester.pumpAndSettle();
    expect(find.text('Moves to next EMI'), findsOneWidget);
    await tester.tap(find.text('Record'));
    await tester.pumpAndSettle();
    final d = f.collections.single;
    expect((d.cashPaise, d.onlinePaise, d.carryForward), (20000, 40000, true));
  });

  testWidgets('collect: cancelling the confirmation sends nothing', (tester) async {
    final f = FieldFake();
    await _open(tester, const CollectScreen(loanId: 'ln_1'), f);
    await tester.tap(find.text('Record collection'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(f.collections, isEmpty);
    expect(find.text('Record collection'), findsOneWidget);
  });

  testWidgets('collect: partial is disabled on the last EMI', (tester) async {
    final f = FieldFake()..loanValue = sampleLoan(last: true);
    await _open(tester, const CollectScreen(loanId: 'ln_1'), f);
    expect(find.textContaining('This is the last EMI'), findsOneWidget);
    await tester.tap(find.text('Partial'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Amount paid now (₹)'), findsNothing);
  });

  testWidgets('collect: a server NOTHING_TO_CARRY is explained', (tester) async {
    final f = FieldFake()..collectError = ApiException(422, 'NOTHING_TO_CARRY');
    await _open(tester, const CollectScreen(loanId: 'ln_1'), f);
    await _record(tester);
    expect(find.textContaining('Nothing can move to the next EMI'), findsOneWidget);
  });

  Future<void> chooseOnline(WidgetTester tester, String method, {String? cash}) async {
    await tester.tap(find.text(method));
    await tester.pumpAndSettle();
    if (cash != null) {
      await tester.enterText(find.widgetWithText(TextField, 'Cash part (₹)'), cash);
      await tester.pump();
    }
    await _record(tester);
  }

  testWidgets('collect: the confirmation says the customer pays on this phone', (tester) async {
    await _open(tester, const CollectScreen(loanId: 'ln_1'), FieldFake());
    await tester.tap(find.text('Online (UPI / card)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Record collection'));
    await tester.pumpAndSettle();
    expect(find.textContaining('pay the online part on this phone'), findsOneWidget);
  });

  testWidgets('collect: online opens checkout with the order, then refreshes once and shows Paid', (tester) async {
    final f = FieldFake();
    final co = FakeCheckout();
    await _open(tester, const CollectScreen(loanId: 'ln_1'), f, co);
    await chooseOnline(tester, 'Online (UPI / card)');
    expect(co.opened.single, (keyId: 'rzp_test_key', gatewayOrderId: 'order_RZP1', amountPaise: 100000));
    expect(f.refreshes, 1);
    expect(find.text('Collected'), findsOneWidget);
    expect(find.text('₹1,000 · Paid'), findsOneWidget);
    expect(find.text('Open payment again'), findsNothing);
  });

  testWidgets('collect: closing checkout without paying stays awaiting with both buttons', (tester) async {
    final f = FieldFake();
    final co = FakeCheckout()..result = false;
    await _open(tester, const CollectScreen(loanId: 'ln_1'), f, co);
    await chooseOnline(tester, 'Online (UPI / card)');
    expect(f.refreshes, 0);
    expect(find.text('Waiting for payment'), findsOneWidget);
    expect(find.text('₹1,000 · Waiting'), findsOneWidget);
    expect(find.text('Open payment again'), findsOneWidget);
    expect(find.text('Check payment'), findsOneWidget);
    await tester.tap(find.text('Open payment again'));
    await tester.pumpAndSettle();
    expect(co.opened.length, 2);
    co.result = true;
    await tester.tap(find.text('Open payment again'));
    await tester.pumpAndSettle();
    expect(f.refreshes, 1);
    expect(find.text('Collected'), findsOneWidget);
  });

  testWidgets('collect: Check payment asks the server and shows Paid once settled', (tester) async {
    final f = FieldFake();
    final co = FakeCheckout()..result = false;
    await _open(tester, const CollectScreen(loanId: 'ln_1'), f, co);
    await chooseOnline(tester, 'Online (UPI / card)');
    f.paidAfterRefresh = false;
    await tester.tap(find.text('Check payment'));
    await tester.pumpAndSettle();
    expect(find.text('Waiting for payment'), findsOneWidget);
    f.paidAfterRefresh = true;
    await tester.tap(find.text('Check payment'));
    await tester.pumpAndSettle();
    expect(find.text('Collected'), findsOneWidget);
    expect(f.refreshes, 2);
  });

  testWidgets('collect: a checkout failure shows a clear message and keeps retry available', (tester) async {
    final f = FieldFake();
    final co = FakeCheckout()..error = ApiException(0, 'PAYMENT_FAILED');
    await _open(tester, const CollectScreen(loanId: 'ln_1'), f, co);
    await chooseOnline(tester, 'Online (UPI / card)');
    expect(find.textContaining('The payment did not go through'), findsOneWidget);
    expect(find.text('Open payment again'), findsOneWidget);
    expect(f.refreshes, 0);
  });

  testWidgets('collect: cash only never opens checkout', (tester) async {
    final f = FieldFake();
    final co = FakeCheckout();
    await _open(tester, const CollectScreen(loanId: 'ln_1'), f, co);
    await _record(tester);
    expect(co.opened, isEmpty);
    expect(f.refreshes, 0);
  });

  testWidgets('collect: cash + online records the cash receipt, then opens checkout for the remainder', (tester) async {
    final f = FieldFake();
    final co = FakeCheckout();
    await _open(tester, const CollectScreen(loanId: 'ln_1'), f, co);
    await chooseOnline(tester, 'Both', cash: '300');
    final d = f.collections.single;
    expect((d.cashPaise, d.onlinePaise), (30000, 70000));
    expect(co.opened.single.amountPaise, 70000);
    expect(find.text('RCP-1'), findsOneWidget);
    expect(find.text('₹300'), findsOneWidget);
    expect(find.text('₹700 · Paid'), findsOneWidget);
  });

  testWidgets('loan detail shows the address when there is one', (tester) async {
    final f = FieldFake()..loanValue = sampleLoan(address: {'line1': '12 MG Road', 'city': 'Pune', 'state': 'MH', 'pincode': '411001'});
    await tester.pumpWidget(_app(const LoanDetailScreen(loanId: 'ln_1'), f));
    await tester.pumpAndSettle();
    expect(find.text('Address'), findsOneWidget);
    expect(find.text('12 MG Road\nPune, MH 411001'), findsOneWidget);
  });

  testWidgets('loan detail hides the address row when there is none', (tester) async {
    await tester.pumpWidget(_app(const LoanDetailScreen(loanId: 'ln_1'), FieldFake()));
    await tester.pumpAndSettle();
    expect(find.text('Asha Rao'), findsOneWidget);
    expect(find.text('Address'), findsNothing);
  });

  testWidgets('handovers: cash is sent in paise and the list shows the pending one', (tester) async {
    final f = FieldFake();
    await tester.pumpWidget(_app(const HandoversScreen(), f));
    await tester.pumpAndSettle();
    expect(find.text('Waiting'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '5000');
    await tester.tap(find.text('Send handover'));
    await tester.pumpAndSettle();
    expect(f.handoverAmounts, [500000]);
  });
}
