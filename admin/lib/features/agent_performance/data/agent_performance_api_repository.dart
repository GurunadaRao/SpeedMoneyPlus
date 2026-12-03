import '../../../core/network/api_client.dart';
import '../domain/agent_performance_models.dart';

class AgentPerformanceApiRepository implements AgentPerformanceRepository {
  AgentPerformanceApiRepository(this._api);
  final ApiClient _api;

  @override
  Future<List<AgentRef>> agents() async =>
      ((await _api.get('/api/admin/agents'))['agents'] as List? ?? const []).map((e) => AgentRef.fromJson((e as Map).cast<String, dynamic>())).toList();

  @override
  Future<AgentPerformance> performance(String agentId, String month) async =>
      AgentPerformance.fromJson(await _api.get('/api/admin/agents/$agentId/performance', query: {'month': month}));

  @override
  Future<void> setTarget(String agentId, {required String month, required int collectionPaise, required int visits}) async {
    await _api.put('/api/admin/agents/$agentId/targets', body: {'month': month, 'collectionPaise': collectionPaise, 'visits': visits});
  }
}
