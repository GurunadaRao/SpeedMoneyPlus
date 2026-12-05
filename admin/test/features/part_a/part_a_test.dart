import 'package:admin/core/network/api_client.dart';
import 'package:admin/core/shell/admin_nav.dart';
import 'package:admin/features/auth/domain/admin_auth_repository.dart';
import 'package:admin/features/auth/presentation/auth_providers.dart';
import 'package:admin/features/finance_ops/domain/finance_ops_models.dart';
import 'package:admin/features/finance_ops/domain/finance_ops_repository.dart';
import 'package:admin/features/finance_ops/presentation/finance_ops_providers.dart';
import 'package:admin/features/finance_ops/presentation/screens/adjustments_screen.dart';
import 'package:admin/features/finance_ops/presentation/screens/payment_reviews_screen.dart';
import 'package:admin/features/service/domain/service_models.dart';
import 'package:admin/features/service/domain/service_repository.dart';
import 'package:admin/features/service/presentation/screens/data_requests_screen.dart';
import 'package:admin/features/service/presentation/screens/grievance_detail_screen.dart';
import 'package:admin/features/service/presentation/screens/grievances_screen.dart';
import 'package:admin/features/service/presentation/service_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/loan_fixtures.dart';
import '../../support/viewport.dart';

final _past = DateTime.now().subtract(const Duration(days: 3)).toUtc().toIso8601String();
final _future = DateTime.now().add(const Duration(days: 3)).toUtc().toIso8601String();

Map<String, dynamic> _grv(String id, {String status = 'open', String? due}) => {
      'grvId': id,
      'uid': 'u1',
      'category': 'payment',
      'subject': 'Wrong amount charged',
      'description': 'I was charged twice for one instalment.',
      'status': status,
      'slaDueAt': due ?? _future,
      'createdAt': _past,
    };

class _FakeService implements ServiceRepository {
  final calls = <String>[];
  var grievanceList = [Grievance.fromJson(_grv('grv_1'))];
  var requests = [DataRequest.fromJson({'dsrId': 'dsr_1', 'uid': 'u1', 'type': 'erasure', 'status': 'pending', 'createdAt': _past, 'dueAt': _future})];

  @override
  Future<List<Grievance>> grievances({GrievanceStatus? status}) async => grievanceList;
  @override
  Future<GrievanceThread> grievance(String id) async => GrievanceThread(
        grievance: grievanceList.first,
        messages: const [GrievanceMessage(fromCustomer: true, text: 'Please fix this', internal: false)],
      );
  @override
  Future<void> assign(String id, {required String assignee}) async => calls.add('assign:$assignee');
  @override
  Future<void> reply(String id, String text, {required bool internal}) async => calls.add('reply:$text:$internal');
  @override
  Future<void> resolve(String id, String resolution) async => calls.add('resolve:$resolution');
  @override
  Future<void> close(String id) async => calls.add('close');
  @override
  Future<List<DataRequest>> dataRequests({String? status}) async => requests;
  @override
  Future<void> decideDataRequest(String id, {required bool approve, required String note}) async => calls.add('decide:$approve:$note');
}

class _FakeFinance implements FinanceOpsRepository {
  final calls = <String>[];
  Object? failWith;
  var list = [
    Adjustment.fromJson({'adjId': 'adj_1', 'loanId': 'ln_aaaaaaaaaaaaaaaaaaaaaaaa', 'kind': 'waiver', 'amountPaise': 50000, 'status': 'pending', 'reason': 'Hardship case', 'requestedBy': 'adm_a'}),
  ];

  @override
  Future<List<Adjustment>> adjustments({String? status}) async => list;
  @override
  Future<void> requestAdjustment(String loanId, {required AdjustmentKind kind, int? amountPaise, required String reason}) async => calls.add('request');
  @override
  Future<void> decideAdjustment(String adjId, {required bool approve, required String note}) async {
    if (failWith != null) throw failWith!;
    calls.add('decide:$approve:$note');
  }

  @override
  Future<PaymentReviews> paymentReviews() async => PaymentReviews.fromJson({
        'parked': [
          {'eventId': 'evt_1', 'reason': 'no matching order', 'gatewayPaymentId': 'pay_XYZ123', 'amountPaise': 120000},
        ],
        'mismatches': const [],
      });
  @override
  Future<void> refund({required String gatewayPaymentId, int? amountPaise, required String reason}) async => calls.add('refund:$gatewayPaymentId:$amountPaise:$reason');
  @override
  Future<void> resolveParked(String eventId, {required String note}) async => calls.add('resolve:$eventId');
}

Future<void> _pump(WidgetTester tester, Widget screen, AdminProfile me, List<Override> overrides) async {
  applyViewport(tester, const Size(900, 3000));
  await tester.pumpWidget(const SizedBox()); // drop any previous scope so the overrides apply afresh
  await tester.pumpWidget(ProviderScope(
    overrides: [adminProfileProvider.overrideWith((ref) async => me), ...overrides],
    child: MaterialApp(home: Scaffold(body: screen)),
  ));
  await tester.pumpAndSettle();
}

void main() {
  group('navigation', () {
    List<String> labels(String? role) => [for (final s in buildNav(role: role)) for (final e in s.entries) e.label];

    test('feature links follow the role', () {
      expect(labels('support'), contains('All Users'));
      expect(labels('support'), isNot(contains('Settings')));
      expect(labels('admin'), containsAll(['All Users', 'Agents & Allocation', 'Cash Handovers', 'Agent Performance', 'Audit Trail']));
      expect(labels('super_admin'), contains('Settings'));
      expect(
        labels('admin'),
        isNot(anyOf([
          contains('Complaints'),
          contains('Data Requests'),
          contains('Waivers & Write-offs'),
          contains('Payment Reviews'),
          contains('Watchlist'),
          contains('Chargebacks'),
          contains('Accounting'),
          contains('Two-factor Sign-in'),
          contains('Staff Security'),
        ])),
      );
      expect(labels(null), isNot(contains('All Users'))); // role not loaded yet: show nothing permissioned
    });

    test('titles and back targets for feature pages', () {
      expect(pageTitle('/admin/grievances'), 'Complaints');
      expect(pageTitle('/admin/grievances/grv_1'), 'Complaint');
      expect(adminBackTarget('/admin/grievances/grv_1'), '/admin/grievances');
    });
  });

  group('complaints', () {
    testWidgets('lists complaints and flags an overdue one', (tester) async {
      final repo = _FakeService()..grievanceList = [Grievance.fromJson(_grv('grv_1', due: _past))];
      await _pump(tester, const GrievancesScreen(), supportAdmin, [serviceRepositoryProvider.overrideWithValue(repo)]);
      expect(find.text('Wrong amount charged'), findsOneWidget);
      expect(find.text('Overdue'), findsOneWidget);
    });

    testWidgets('a role without the permission sees a notice, not the list', (tester) async {
      await _pump(tester, const GrievancesScreen(), underwriter, [serviceRepositoryProvider.overrideWithValue(_FakeService())]);
      expect(find.text('Wrong amount charged'), findsNothing);
      expect(find.textContaining('does not include'), findsOneWidget);
    });

    testWidgets('staff can reply to the customer and leave an internal note', (tester) async {
      final repo = _FakeService();
      await _pump(tester, const GrievanceDetailScreen(grvId: 'grv_1'), supportAdmin, [serviceRepositoryProvider.overrideWithValue(repo)]);
      expect(find.text('Please fix this'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'We are checking');
      await tester.tap(find.widgetWithText(FilledButton, 'Send'));
      await tester.pumpAndSettle();
      expect(repo.calls, ['reply:We are checking:false']);

      await tester.tap(find.byType(Checkbox));
      await tester.enterText(find.byType(TextField), 'Called the bank');
      await tester.tap(find.widgetWithText(FilledButton, 'Save note'));
      await tester.pumpAndSettle();
      expect(repo.calls.last, 'reply:Called the bank:true');
    });

    testWidgets('resolving asks for a written resolution first', (tester) async {
      final repo = _FakeService();
      await _pump(tester, const GrievanceDetailScreen(grvId: 'grv_1'), supportAdmin, [serviceRepositoryProvider.overrideWithValue(repo)]);
      await tester.tap(find.widgetWithText(FilledButton, 'Resolve'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Resolve').last); // too short: refused by the dialog
      await tester.pumpAndSettle();
      expect(repo.calls, isEmpty);

      await tester.enterText(find.byType(TextField).last, 'Refunded the extra charge to your account.');
      await tester.tap(find.widgetWithText(FilledButton, 'Resolve').last);
      await tester.pumpAndSettle();
      expect(repo.calls, ['resolve:Refunded the extra charge to your account.']);
    });
  });

  group('data requests', () {
    testWidgets('approving an erasure (archives the customer) needs a note, then calls the server', (tester) async {
      final repo = _FakeService();
      await _pump(tester, const DataRequestsScreen(), adminA, [serviceRepositoryProvider.overrideWithValue(repo)]);
      expect(find.text('Erasure'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Approve and archive'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Identity verified by phone');
      await tester.tap(find.widgetWithText(FilledButton, 'Archive'));
      await tester.pumpAndSettle();
      expect(repo.calls, ['decide:true:Identity verified by phone']);
    });

    testWidgets('support cannot see data requests', (tester) async {
      await _pump(tester, const DataRequestsScreen(), supportAdmin, [serviceRepositoryProvider.overrideWithValue(_FakeService())]);
      expect(find.text('Erasure'), findsNothing);
    });
  });

  group('waivers and write-offs', () {
    testWidgets('the requester cannot decide their own request; another admin can', (tester) async {
      final repo = _FakeFinance();
      await _pump(tester, const AdjustmentsScreen(), adminA, [financeOpsRepositoryProvider.overrideWithValue(repo)]); // adm_a asked
      expect(find.text('Waiver · ₹500'), findsOneWidget);
      expect(find.text('Approve'), findsNothing);

      await _pump(tester, const AdjustmentsScreen(), adminB, [financeOpsRepositoryProvider.overrideWithValue(repo)]);
      await tester.tap(find.widgetWithText(FilledButton, 'Approve'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Checked the hardship papers');
      await tester.tap(find.widgetWithText(FilledButton, 'Approve').last);
      await tester.pumpAndSettle();
      expect(repo.calls, ['decide:true:Checked the hardship papers']);
    });

    testWidgets('an underwriter can read requests but cannot ask or decide', (tester) async {
      await _pump(tester, const AdjustmentsScreen(), underwriter, [financeOpsRepositoryProvider.overrideWithValue(_FakeFinance())]);
      expect(find.text('Waiver · ₹500'), findsOneWidget);
      expect(find.text('New request'), findsNothing);
      expect(find.text('Approve'), findsNothing);
    });

    testWidgets('a refused decision shows the server copy', (tester) async {
      final repo = _FakeFinance()..failWith = ApiException(403, 'FOUR_EYES');
      await _pump(tester, const AdjustmentsScreen(), adminB, [financeOpsRepositoryProvider.overrideWithValue(repo)]);
      await tester.tap(find.widgetWithText(FilledButton, 'Approve'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Looks fine to me');
      await tester.tap(find.widgetWithText(FilledButton, 'Approve').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('different person'), findsOneWidget);
    });
  });

  group('payment reviews', () {
    testWidgets('refunds a parked payment in full', (tester) async {
      final repo = _FakeFinance();
      await _pump(tester, const PaymentReviewsScreen(), adminA, [financeOpsRepositoryProvider.overrideWithValue(repo)]);
      expect(find.text('₹1,200'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Refund'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Reason'), 'Paid by mistake');
      await tester.tap(find.widgetWithText(FilledButton, 'Refund').last);
      await tester.pumpAndSettle();
      expect(repo.calls, ['refund:pay_XYZ123:null:Paid by mistake']);
    });

    testWidgets('an underwriter is not shown payment reviews', (tester) async {
      await _pump(tester, const PaymentReviewsScreen(), underwriter, [financeOpsRepositoryProvider.overrideWithValue(_FakeFinance())]);
      expect(find.text('₹1,200'), findsNothing);
    });
  });

  group('no overflow on phones and tablets', () {
    overflowSweep('service and finance screens', (t) async {
      final service = [serviceRepositoryProvider.overrideWithValue(_FakeService())];
      final finance = [financeOpsRepositoryProvider.overrideWithValue(_FakeFinance())];
      await _pump(t, const GrievancesScreen(), adminA, service);
      await _pump(t, const GrievanceDetailScreen(grvId: 'grv_1'), adminA, service);
      await _pump(t, const DataRequestsScreen(), adminA, service);
      await _pump(t, const AdjustmentsScreen(), adminB, finance);
      await _pump(t, const PaymentReviewsScreen(), adminA, finance);
    });
  });
}
