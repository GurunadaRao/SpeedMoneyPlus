import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';

int _int(Object? v) => (v as num?)?.toInt() ?? 0;
Map<String, dynamic> _map(Object? v) => v is Map ? v.cast<String, dynamic>() : const {};
DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;
List<Map<String, dynamic>> _list(Object? v) => [for (final e in (v is List ? v : const [])) if (e is Map) e.cast<String, dynamic>()];

/// A field agent (`/api/admin/agents`). Phone is masked by the server.
class AgentItem {
  const AgentItem({required this.agentId, required this.name, this.email, this.phoneMasked, required this.status, required this.cashInHandPaise, required this.activeAssignments, this.lastLoginAt});

  factory AgentItem.fromJson(Map<String, dynamic> j) => AgentItem(
        agentId: j['agentId'] as String? ?? '',
        name: j['name'] as String? ?? 'Agent',
        email: j['email'] as String?,
        phoneMasked: j['phoneMasked'] as String?,
        status: j['status'] as String? ?? 'active',
        cashInHandPaise: _int(j['cashInHandPaise']),
        activeAssignments: _int(j['activeAssignments']),
        lastLoginAt: _date(j['lastLoginAt']),
      );

  final String agentId;
  final String name;
  final String? email;
  final String? phoneMasked;
  final String status;
  final int cashInHandPaise;
  final int activeAssignments;
  final DateTime? lastLoginAt;

  bool get active => status == 'active';
}

/// One agent's workspace numbers (`/api/admin/agents/:id`).
class AgentOverview {
  const AgentOverview({required this.agent, required this.activeAssignments, required this.overdueLoans, required this.todayCollections, required this.todayTotalPaise, required this.todayCashPaise, required this.todayOnlinePaise, required this.pendingHandoverPaise});

  factory AgentOverview.fromJson(Map<String, dynamic> j) {
    final t = _map(j['today']);
    return AgentOverview(
      agent: AgentItem.fromJson(_map(j['agent'])),
      activeAssignments: _int(j['activeAssignments']),
      overdueLoans: _int(j['overdueLoans']),
      todayCollections: _int(t['collections']),
      todayTotalPaise: _int(t['totalPaise']),
      todayCashPaise: _int(t['cashPaise']),
      todayOnlinePaise: _int(t['onlinePaise']),
      pendingHandoverPaise: _int(j['pendingHandoverPaise']),
    );
  }

  final AgentItem agent;
  final int activeAssignments;
  final int overdueLoans;
  final int todayCollections;
  final int todayTotalPaise;
  final int todayCashPaise;
  final int todayOnlinePaise;
  final int pendingHandoverPaise;
}

class AgentCustomer {
  const AgentCustomer({required this.name, this.phoneMasked, required this.loanId, this.outstandingPaise, this.nextDueDate, required this.overdue});

  factory AgentCustomer.fromJson(Map<String, dynamic> j) => AgentCustomer(
        name: (j['name'] as String?)?.trim().isNotEmpty == true ? j['name'] as String : 'Customer',
        phoneMasked: j['phoneMasked'] as String?,
        loanId: j['loanId'] as String? ?? '',
        outstandingPaise: (j['outstandingPaise'] as num?)?.toInt(),
        nextDueDate: j['nextDueDate'] as String?,
        overdue: j['overdue'] == true,
      );

  final String name;
  final String? phoneMasked;
  final String loanId;
  final int? outstandingPaise;
  final String? nextDueDate;
  final bool overdue;
}

class AgentCollection {
  const AgentCollection({required this.paymentId, required this.loanId, required this.amountPaise, required this.channel, required this.status, this.receiptNo, this.createdAt});

  factory AgentCollection.fromJson(Map<String, dynamic> j) => AgentCollection(
        paymentId: j['paymentId'] as String? ?? '',
        loanId: j['loanId'] as String? ?? '',
        amountPaise: _int(j['amountPaise']),
        channel: j['channel'] as String? ?? '',
        status: j['status'] as String? ?? '',
        receiptNo: j['receiptNo'] as String?,
        createdAt: _date(j['createdAt']),
      );

  final String paymentId;
  final String loanId;
  final int amountPaise;
  final String channel;
  final String status;
  final String? receiptNo;
  final DateTime? createdAt;
}

class CashHandover {
  const CashHandover({required this.handoverId, required this.agentId, required this.amountPaise, this.note, required this.status, this.createdAt});

  factory CashHandover.fromJson(Map<String, dynamic> j) => CashHandover(
        handoverId: j['handoverId'] as String? ?? '',
        agentId: j['agentId'] as String? ?? '',
        amountPaise: _int(j['amountPaise']),
        note: j['note'] as String?,
        status: j['status'] as String? ?? 'submitted',
        createdAt: _date(j['createdAt']),
      );

  final String handoverId;
  final String agentId;
  final int amountPaise;
  final String? note;
  final String status;
  final DateTime? createdAt;
}

/// Field agents over `/api/admin/agents*` and `/api/admin/handovers*`.
abstract interface class AgentsRepository {
  Future<List<AgentItem>> list();
  Future<AgentOverview> overview(String agentId);
  Future<List<AgentCustomer>> customers(String agentId);
  Future<List<AgentCollection>> collections(String agentId);
  Future<AgentItem> create({required String name, required String email, required String phone, required String password});
  Future<void> setStatus(String agentId, {required bool active, required String reason});
  Future<void> setPassword(String agentId, String password);
  Future<List<CashHandover>> handovers({String? status});
  Future<void> confirmHandover(String handoverId);
}

class AgentsApiRepository implements AgentsRepository {
  AgentsApiRepository(this._api);

  final ApiClient _api;

  @override
  Future<List<AgentItem>> list() async => _list((await _api.get('/api/admin/agents'))['agents']).map(AgentItem.fromJson).toList();

  @override
  Future<AgentOverview> overview(String agentId) async => AgentOverview.fromJson(await _api.get('/api/admin/agents/$agentId'));

  @override
  Future<List<AgentCustomer>> customers(String agentId) async =>
      _list((await _api.get('/api/admin/agents/$agentId/customers'))['customers']).map(AgentCustomer.fromJson).toList();

  @override
  Future<List<AgentCollection>> collections(String agentId) async =>
      _list((await _api.get('/api/admin/agents/$agentId/collections'))['collections']).map(AgentCollection.fromJson).toList();

  @override
  Future<AgentItem> create({required String name, required String email, required String phone, required String password}) async =>
      AgentItem.fromJson(await _api.post('/api/admin/agents', body: {'name': name, 'email': email, 'phone': phone, 'password': password}));

  @override
  Future<void> setStatus(String agentId, {required bool active, required String reason}) =>
      _api.post('/api/admin/agents/$agentId/status', body: {'status': active ? 'active' : 'suspended', 'reason': reason});

  @override
  Future<void> setPassword(String agentId, String password) => _api.post('/api/admin/agents/$agentId/password', body: {'password': password});

  @override
  Future<List<CashHandover>> handovers({String? status}) async =>
      _list((await _api.get('/api/admin/handovers', query: {'status': ?status}))['handovers']).map(CashHandover.fromJson).toList();

  @override
  Future<void> confirmHandover(String handoverId) => _api.post('/api/admin/handovers/$handoverId/confirm');
}

final agentsRepositoryProvider = Provider<AgentsRepository>((ref) => AgentsApiRepository(ref.watch(apiClientProvider)));

final agentsProvider = FutureProvider.autoDispose<List<AgentItem>>((ref) => ref.watch(agentsRepositoryProvider).list(), retry: (_, _) => null);
final agentOverviewProvider =
    FutureProvider.autoDispose.family<AgentOverview, String>((ref, id) => ref.watch(agentsRepositoryProvider).overview(id), retry: (_, _) => null);
final agentCustomersProvider =
    FutureProvider.autoDispose.family<List<AgentCustomer>, String>((ref, id) => ref.watch(agentsRepositoryProvider).customers(id), retry: (_, _) => null);
final agentCollectionsProvider =
    FutureProvider.autoDispose.family<List<AgentCollection>, String>((ref, id) => ref.watch(agentsRepositoryProvider).collections(id), retry: (_, _) => null);
final handoversProvider =
    FutureProvider.autoDispose.family<List<CashHandover>, String?>((ref, status) => ref.watch(agentsRepositoryProvider).handovers(status: status), retry: (_, _) => null);
