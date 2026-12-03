import 'package:admin/features/agents/agents_data.dart';
import 'package:admin/features/auth/presentation/auth_providers.dart';
import 'package:admin/features/loans/presentation/loans_providers.dart';
import 'package:admin/features/loans/presentation/screens/loan_detail_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/loan_fixtures.dart';

const _ready = {'documentsSubmitted': true, 'kycVerified': true, 'bankSubmitted': true, 'bankVerified': true, 'agreementSigned': true};

AgentItem _agent(String id, String name, {String status = 'active', int load = 0}) =>
    AgentItem.fromJson({'agentId': id, 'name': name, 'phoneMasked': 'XXXXXX1111', 'status': status, 'activeAssignments': load});

Future<FakeLoansRepository> _open(WidgetTester t, List<AgentItem> agents) async {
  t.view.physicalSize = const Size(900, 3000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final repo = FakeLoansRepository(initial: buildDetail(status: 'ACTIVE', checklist: _ready, bank: bankJson, summary: {'outstandingPaise': 1300000, 'paidPaise': 0, 'nextDueDate': '2027-01-10', 'overdue': false}));
  await t.pumpWidget(ProviderScope(
    overrides: [
      loansRepositoryProvider.overrideWithValue(repo),
      adminProfileProvider.overrideWith((ref) async => adminA),
      agentsProvider.overrideWith((ref) async => agents),
    ],
    child: const MaterialApp(home: Scaffold(body: LoanDetailScreen(loanId: 'ln_aaaaaaaaaaaaaaaaaaaaaaaa'))),
  ));
  await t.pumpAndSettle();
  await t.tap(find.text('Assign field agent'));
  await t.pumpAndSettle();
  return repo;
}

void main() {
  testWidgets('assign: pick an active agent from a list (no typing ids); suspended agents are not offered', (t) async {
    final repo = await _open(t, [_agent('agt_suresh01', 'Suresh', load: 3), _agent('agt_anita0001', 'Anita'), _agent('agt_old000001', 'Old Agent', status: 'suspended')]);
    expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);
    expect(find.byType(TextField), findsNothing, reason: 'no free-text agent id any more');
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Unassign')).onPressed, isNull, reason: 'nothing changed yet');

    await t.tap(find.byType(DropdownButtonFormField<String>));
    await t.pumpAndSettle();
    expect(find.textContaining('Suresh · XXXXXX1111 · 3 customers'), findsWidgets);
    expect(find.textContaining('Old Agent'), findsNothing);
    await t.tap(find.textContaining('Anita').last);
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Assign'));
    await t.pumpAndSettle();
    expect(repo.calls, contains('assign:agt_anita0001'));
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('assign: with no active agents it says how to create one', (t) async {
    await _open(t, [_agent('agt_old000001', 'Old Agent', status: 'suspended')]);
    expect(find.text('There are no active field agents yet. Create one under Agents first.'), findsOneWidget);
  });
}
