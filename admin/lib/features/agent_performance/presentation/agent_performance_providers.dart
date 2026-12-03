import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../data/agent_performance_api_repository.dart';
import '../domain/agent_performance_models.dart';

final agentPerformanceRepositoryProvider = Provider<AgentPerformanceRepository>((ref) => AgentPerformanceApiRepository(ref.watch(apiClientProvider)));

final agentListProvider = FutureProvider.autoDispose<List<AgentRef>>((ref) => ref.watch(agentPerformanceRepositoryProvider).agents(), retry: (_, _) => null);

/// (agentId, month `YYYY-MM`).
final agentPerformanceProvider = FutureProvider.autoDispose.family<AgentPerformance, (String, String)>(
  (ref, key) => ref.watch(agentPerformanceRepositoryProvider).performance(key.$1, key.$2),
  retry: (_, _) => null,
);
