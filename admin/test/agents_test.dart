import 'dart:convert';

import 'package:admin/core/network/api_client.dart';
import 'package:admin/features/agents/agents_data.dart';
import 'package:admin/features/agents/agents_screens.dart';
import 'package:admin/features/auth/domain/admin_auth_repository.dart';
import 'package:admin/features/auth/presentation/auth_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'support/viewport.dart';

const _agent = {'agentId': 'agt_1', 'name': 'Suresh', 'email': 's@sm.in', 'phoneMasked': 'XXXXXX1111', 'status': 'active', 'cashInHandPaise': 250000, 'activeAssignments': 3};

class _Fake implements AgentsRepository {
  final calls = <String>[];
  @override
  Future<List<AgentItem>> list() async => [AgentItem.fromJson(_agent)];
  @override
  Future<AgentOverview> overview(String agentId) async => AgentOverview.fromJson({
        'agent': _agent,
        'activeAssignments': 3,
        'overdueLoans': 1,
        'today': {'collections': 2, 'totalPaise': 400000, 'cashPaise': 300000, 'onlinePaise': 100000},
        'pendingHandoverPaise': 150000,
      });
  @override
  Future<List<AgentCustomer>> customers(String agentId) async => [
        AgentCustomer.fromJson({'name': 'Priya Sharma', 'phoneMasked': 'XXXXXX4321', 'loanId': 'ln_1', 'outstandingPaise': 750000, 'overdue': true}),
      ];
  @override
  Future<List<AgentCollection>> collections(String agentId) async => [];
  @override
  Future<AgentItem> create({required String name, required String email, required String phone, required String password}) async {
    calls.add('create:$name:$email:$phone');
    return AgentItem.fromJson({..._agent, 'name': name});
  }

  @override
  Future<void> setStatus(String agentId, {required bool active, required String reason}) async => calls.add('status:$agentId:$active:$reason');
  @override
  Future<void> setPassword(String agentId, String password) async => calls.add('password:$agentId');
  @override
  Future<List<CashHandover>> handovers({String? status}) async => [
        CashHandover.fromJson({'handoverId': 'hov_1', 'agentId': 'agt_1', 'amountPaise': 150000, 'status': 'submitted'}),
      ];
  @override
  Future<void> confirmHandover(String handoverId) async => calls.add('confirm:$handoverId');
}

Future<void> _pump(WidgetTester t, Widget screen, _Fake repo, {String role = 'admin'}) async {
  applyViewport(t, const Size(1000, 2600));
  await t.pumpWidget(const SizedBox());
  await t.pumpWidget(ProviderScope(
    overrides: [
      agentsRepositoryProvider.overrideWithValue(repo),
      adminProfileProvider.overrideWith((ref) async => AdminProfile(adminId: 'a', email: 'a@x.in', name: 'Asha', role: role)),
    ],
    child: MaterialApp(home: Scaffold(body: screen)),
  ));
  await t.pumpAndSettle();
}

void main() {
  test('repository paths and bodies', () async {
    final seen = <String>[];
    final api = ApiClient(
      baseUrl: 'http://x',
      tokenProvider: () async => 't',
      client: MockClient((r) async {
        seen.add('${r.method} ${r.url.path} ${r.body}');
        return http.Response(jsonEncode({'agents': [], 'handovers': [], ..._agent}), 200);
      }),
    );
    final repo = AgentsApiRepository(api);
    await repo.create(name: 'Suresh', email: 's@sm.in', phone: '9876543210', password: 'Long-Password-1');
    await repo.setStatus('agt_1', active: false, reason: 'Left the company');
    await repo.confirmHandover('hov_1');
    expect(seen[0], 'POST /api/admin/agents {"name":"Suresh","email":"s@sm.in","phone":"9876543210","password":"Long-Password-1"}');
    expect(seen[1], 'POST /api/admin/agents/agt_1/status {"status":"suspended","reason":"Left the company"}');
    expect(seen[2], startsWith('POST /api/admin/handovers/hov_1/confirm'));
  });

  testWidgets('agents list shows workload and cash; managers can add', (t) async {
    await _pump(t, const AgentsScreen(), _Fake());
    expect(find.text('Suresh'), findsOneWidget);
    expect(find.textContaining('3 customers · ₹2,500 cash in hand'), findsOneWidget);
    expect(find.text('New agent'), findsOneWidget);
  });

  testWidgets('an underwriter sees agents but cannot add or control them', (t) async {
    await _pump(t, const AgentsScreen(), _Fake(), role: 'underwriter');
    expect(find.text('New agent'), findsNothing);
    await _pump(t, const AgentWorkspaceScreen(agentId: 'agt_1'), _Fake(), role: 'underwriter');
    expect(find.text('Account Control'), findsNothing);
  });

  testWidgets('workspace: today, customers, suspend with a reason', (t) async {
    final repo = _Fake();
    await _pump(t, const AgentWorkspaceScreen(agentId: 'agt_1'), repo);
    expect(find.text('₹4,000'), findsOneWidget); // collected today
    expect(find.text('Priya Sharma'), findsOneWidget);
    expect(find.text('OVERDUE'), findsNWidgets(2)); // the Overdue tile label and the customer's pill
    await t.tap(find.text('Suspend'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'Left the company');
    await t.tap(find.widgetWithText(FilledButton, 'Suspend').last);
    await t.pumpAndSettle();
    expect(repo.calls, contains('status:agt_1:false:Left the company'));
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('create agent validates every field before sending', (t) async {
    final repo = _Fake();
    await _pump(t, const CreateAgentScreen(), repo);
    await t.tap(find.text('Create agent'));
    await t.pumpAndSettle();
    expect(find.text("Enter the agent's name"), findsOneWidget);
    expect(find.text('Enter a 10-digit mobile number'), findsOneWidget);
    expect(find.text('Enter a password'), findsOneWidget);
    expect(repo.calls, isEmpty);
  });

  test('agent password: no strength rules, same as the server (1–128 characters)', () {
    for (final ok in ['a', 'agent', 'Short1A', 'alllowercase123', 'Agent1-Field-2026']) {
      expect(staffPasswordError(ok, name: 'Suresh Kumar', email: 'agent1@sm.in'), isNull, reason: ok);
    }
    expect(staffPasswordError(''), 'Enter a password');
    expect(staffPasswordError('x' * 129), 'Use at most 128 characters');
  });

  test('the server says which password rule failed', () {
    expect(ApiException(422, 'WEAK_PASSWORD', {'rule': 'upper, lower case and a digit'}).message, 'That password is too weak. It needs upper, lower case and a digit.');
    expect(ApiException(422, 'WEAK_PASSWORD').message, 'That password is too weak.');
  });

  test('a refused action says why, never just "Something went wrong"', () {
    expect(ApiException(409, 'OPEN_LOAN_EXISTS').message, contains('still has an open loan'));
    expect(ApiException(409, 'SOME_NEW_RULE').message, 'Some new rule.', reason: 'a code with no message still explains itself');
    for (final e in [ApiException(500, 'INTERNAL'), ApiException(503, 'PAYMENT_PROVIDER_UNAVAILABLE'), ApiException(400, '')]) {
      expect(e.message, 'Something went wrong. Please try again.', reason: 'only real failures stay generic');
    }
  });

  testWidgets('a submitted handover can be confirmed', (t) async {
    final repo = _Fake();
    await _pump(t, const HandoversScreen(), repo);
    expect(find.text('₹1,500'), findsOneWidget);
    await t.tap(find.text('Confirm received'));
    await t.pumpAndSettle();
    expect(repo.calls, contains('confirm:hov_1'));
    await t.pump(const Duration(seconds: 6));
  });

  group('no overflow on phones and tablets', () {
    overflowSweep('agents, workspace, create, handovers', (t) async {
      await _pump(t, const AgentsScreen(), _Fake());
      await _pump(t, const AgentWorkspaceScreen(agentId: 'agt_1'), _Fake());
      await _pump(t, const CreateAgentScreen(), _Fake());
      await _pump(t, const HandoversScreen(), _Fake());
    });
  });
}
