import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../data/config_api_repository.dart';
import '../domain/config_models.dart';

final configRepositoryProvider = Provider<ConfigRepository>((ref) => ConfigApiRepository(ref.watch(apiClientProvider)));

final appConfigProvider = FutureProvider.autoDispose<AppConfigState>((ref) => ref.watch(configRepositoryProvider).config(), retry: (_, _) => null);
final lendingPolicyProvider = FutureProvider.autoDispose<LendingPolicy>((ref) => ref.watch(configRepositoryProvider).lendingPolicy(), retry: (_, _) => null);
final jobsProvider = FutureProvider.autoDispose<List<JobState>>((ref) => ref.watch(configRepositoryProvider).jobs(), retry: (_, _) => null);
