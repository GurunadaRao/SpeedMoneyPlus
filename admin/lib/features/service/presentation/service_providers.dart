import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../data/service_api_repository.dart';
import '../domain/service_models.dart';
import '../domain/service_repository.dart';

/// The only place the concrete repository is chosen; override in tests with a fake.
final serviceRepositoryProvider = Provider<ServiceRepository>((ref) => ServiceApiRepository(ref.watch(apiClientProvider)));

final grievancesProvider = FutureProvider.autoDispose.family<List<Grievance>, GrievanceStatus?>(
  (ref, status) => ref.watch(serviceRepositoryProvider).grievances(status: status),
  retry: (_, _) => null,
);

final grievanceThreadProvider = FutureProvider.autoDispose.family<GrievanceThread, String>(
  (ref, id) => ref.watch(serviceRepositoryProvider).grievance(id),
  retry: (_, _) => null,
);

final dataRequestsProvider = FutureProvider.autoDispose.family<List<DataRequest>, String?>(
  (ref, status) => ref.watch(serviceRepositoryProvider).dataRequests(status: status),
  retry: (_, _) => null,
);
