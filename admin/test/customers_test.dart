import 'dart:convert';

import 'package:admin/core/network/api_client.dart';
import 'package:admin/features/auth/domain/admin_auth_repository.dart';
import 'package:admin/features/auth/presentation/auth_providers.dart';
import 'package:admin/features/customers/data/customers_repository.dart';
import 'package:admin/features/customers/domain/customer_models.dart';
import 'package:admin/features/customers/presentation/customers_screen.dart';
import 'package:admin/features/customers/presentation/profile_requests_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'support/viewport.dart';

const _dossier = {
  'customer': {'uid': 'u_123456', 'name': 'Priya Sharma', 'phoneMasked': 'XXXXXX4321', 'emailMasked': 'p***@x.in', 'accountStatus': 'active'},
  'profile': {'dob': '1992-04-12', 'gender': 'female', 'address': {'city': 'Pune', 'state': 'Maharashtra', 'pincode': '411001'}},
  'loans': [],
  'totals': {'loans': 2, 'open': 1, 'outstandingPaise': 750000, 'paidPaise': 250000},
};

class _Fake implements CustomersRepository {
  final calls = <String>[];
  @override
  Future<CustomerPage> list({String? status, String? phone, int? cursor}) async {
    calls.add('list:$status:$phone');
    return CustomerPage.fromJson({'customers': [_dossier['customer']]});
  }

  @override
  Future<CustomerDossier> dossier(String uid) async => CustomerDossier.fromJson(Map<String, dynamic>.from(_dossier));
  @override
  Future<void> setAccess(String uid, {required bool suspend, required String reason}) async => calls.add('access:$uid:$suspend:$reason');
  @override
  Future<void> erase(String uid, {required String reason}) async => calls.add('erase:$uid:$reason');
  @override
  Future<List<EditRequest>> editRequests({String? status}) async => [
        EditRequest.fromJson({'requestId': 'per_1', 'uid': 'u_123456', 'requestedFields': ['firstName'], 'reason': 'Name misspelt', 'reasonCategory': 'name_correction', 'status': 'pending'}),
      ];
  @override
  Future<void> approveEdit(String requestId, {required DateTime until, String? note}) async =>
      calls.add('approve:$requestId:${until.difference(DateTime.now()).inHours}');
  @override
  Future<void> rejectEdit(String requestId, {required String note}) async => calls.add('reject:$requestId:$note');
}

Future<void> _pump(WidgetTester t, Widget screen, _Fake repo, {String role = 'admin'}) async {
  applyViewport(t, const Size(1000, 2400));
  await t.pumpWidget(ProviderScope(
    overrides: [
      customersRepositoryProvider.overrideWithValue(repo),
      adminProfileProvider.overrideWith((ref) async => AdminProfile(adminId: 'a', email: 'a@x.in', name: 'Asha', role: role)),
    ],
    child: MaterialApp(home: Scaffold(body: screen)),
  ));
  await t.pumpAndSettle();
}

void main() {
  test('repository sends the exact paths and bodies', () async {
    final seen = <String>[];
    final api = ApiClient(
      baseUrl: 'http://x',
      tokenProvider: () async => 't',
      client: MockClient((r) async {
        seen.add('${r.method} ${r.url.path}${r.url.query.isEmpty ? '' : '?${r.url.query}'} ${r.body}');
        return http.Response(jsonEncode({'customers': [], 'requests': []}), 200);
      }),
    );
    final repo = CustomersApiRepository(api);
    await repo.list(phone: '9876543210');
    await repo.setAccess('u1', suspend: true, reason: 'Fraud check');
    await repo.erase('u1', reason: 'Customer asked');
    await repo.rejectEdit('per_1', note: 'Attach proof');
    expect(seen[0], startsWith('GET /api/admin/customers?phone=9876543210'));
    expect(seen[1], 'POST /api/admin/users/u1/access {"action":"suspend","reason":"Fraud check"}');
    expect(seen[2], 'POST /api/admin/users/u1/erase {"reason":"Customer asked","confirm":"DELETE"}');
    expect(seen[3], 'POST /api/admin/profile-edit-requests/per_1/reject {"decisionNote":"Attach proof"}');
  });

  testWidgets('ledger lists customers with masked contact and status', (t) async {
    final repo = _Fake();
    await _pump(t, const CustomersScreen(), repo);
    expect(find.text('Priya Sharma'), findsOneWidget);
    expect(find.textContaining('XXXXXX4321'), findsOneWidget);
    expect(find.text('ACTIVE'), findsWidgets);
    await t.tap(find.widgetWithText(ChoiceChip, 'Suspended'));
    await t.pumpAndSettle();
    expect(repo.calls.last, 'list:suspended:null');
  });

  testWidgets('dossier: totals and profile; suspend needs a reason; erase needs DELETE', (t) async {
    final repo = _Fake();
    await _pump(t, const CustomerDossierScreen(uid: 'u_123456'), repo);
    expect(find.text('₹7,500'), findsOneWidget);
    expect(find.text('Pune, Maharashtra'), findsOneWidget);

    await t.tap(find.text('Suspend'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'Fraud check pending');
    await t.tap(find.widgetWithText(FilledButton, 'Suspend').last);
    await t.pumpAndSettle();
    expect(repo.calls, contains('access:u_123456:true:Fraud check pending'));
    await t.pump(const Duration(seconds: 6)); // toast timer

    await t.tap(find.text('Erase personal data'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).at(0), 'Customer asked to be forgotten');
    await t.enterText(find.byType(TextField).at(1), 'delete'); // wrong case: still disabled
    await t.pump();
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Erase')).onPressed, isNull);
    await t.enterText(find.byType(TextField).at(1), 'DELETE');
    await t.pump();
    await t.tap(find.widgetWithText(FilledButton, 'Erase'));
    await t.pumpAndSettle();
    expect(repo.calls, contains('erase:u_123456:Customer asked to be forgotten'));
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('a role without users.manage sees no account control', (t) async {
    await _pump(t, const CustomerDossierScreen(uid: 'u_123456'), _Fake(), role: 'underwriter');
    expect(find.text('Account Control'), findsNothing);
  });

  testWidgets('edit requests: approve grants a limited window, reject sends a note', (t) async {
    final repo = _Fake();
    await _pump(t, const ProfileRequestsScreen(), repo);
    expect(find.text('First name'), findsOneWidget);
    await t.tap(find.text('Approve'));
    await t.pumpAndSettle();
    await t.tap(find.text('1 day'));
    await t.pumpAndSettle();
    expect(repo.calls.last, anyOf('approve:per_1:23', 'approve:per_1:24'));
    await t.pump(const Duration(seconds: 6));

    await t.tap(find.text('Reject'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'Attach a document');
    await t.tap(find.widgetWithText(FilledButton, 'Reject').last);
    await t.pumpAndSettle();
    expect(repo.calls.last, 'reject:per_1:Attach a document');
    await t.pump(const Duration(seconds: 6));
  });

  group('no overflow on phones and tablets', () {
    overflowSweep('customers, dossier, profile requests', (t) async {
      await _pump(t, const CustomersScreen(), _Fake());
      await _pump(t, const CustomerDossierScreen(uid: 'u_123456'), _Fake());
      await _pump(t, const ProfileRequestsScreen(), _Fake());
    });
  });
}
