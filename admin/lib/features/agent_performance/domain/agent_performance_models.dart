class AgentRef {
  const AgentRef({required this.id, required this.name, this.status = ''});
  final String id;
  final String name;
  final String status;

  factory AgentRef.fromJson(Map<String, dynamic> j) {
    final name = j['name'] as String?;
    final email = j['email'] as String?;
    final id = j['agentId'] as String? ?? '';
    return AgentRef(id: id, name: (name != null && name.isNotEmpty) ? name : (email ?? id), status: j['status'] as String? ?? '');
  }
}

class AgentTarget {
  const AgentTarget({required this.collectionPaise, required this.visits, this.collectionPct, this.visitsPct});
  final int collectionPaise;
  final int visits;
  final int? collectionPct;
  final int? visitsPct;
}

class AgentPerformance {
  const AgentPerformance({required this.agentId, required this.month, required this.collectedPaise, required this.visits, required this.promisesMade, required this.promisesKept, required this.promisesBroken, required this.promisesOpen, this.promiseKeptPct, this.target});
  final String agentId;
  final String month; // YYYY-MM
  final int collectedPaise;
  final int visits;
  final int promisesMade, promisesKept, promisesBroken, promisesOpen;
  final int? promiseKeptPct;
  final AgentTarget? target;

  factory AgentPerformance.fromJson(Map<String, dynamic> j) {
    int n(Object? v) => (v as num?)?.toInt() ?? 0;
    final p = (j['promises'] as Map?)?.cast<String, dynamic>() ?? const {};
    final t = (j['target'] as Map?)?.cast<String, dynamic>();
    return AgentPerformance(
      agentId: j['agentId'] as String? ?? '',
      month: j['month'] as String? ?? '',
      collectedPaise: n(j['collectedPaise']),
      visits: n(j['visits']),
      promisesMade: n(p['made']),
      promisesKept: n(p['kept']),
      promisesBroken: n(p['broken']),
      promisesOpen: n(p['open']),
      promiseKeptPct: (j['promiseKeptPct'] as num?)?.toInt(),
      target: t == null
          ? null
          : AgentTarget(collectionPaise: n(t['collectionPaise']), visits: n(t['visits']), collectionPct: (t['collectionPct'] as num?)?.toInt(), visitsPct: (t['visitsPct'] as num?)?.toInt()),
    );
  }
}

/// Field-agent performance and monthly targets (`/api/admin/agents/*`).
abstract interface class AgentPerformanceRepository {
  Future<List<AgentRef>> agents();
  Future<AgentPerformance> performance(String agentId, String month);
  Future<void> setTarget(String agentId, {required String month, required int collectionPaise, required int visits});
}
