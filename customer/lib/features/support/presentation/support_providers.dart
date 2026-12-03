import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../data/support_api_repository.dart';
import '../domain/support_models.dart';
import '../domain/support_repository.dart';

final supportRepositoryProvider = Provider<SupportRepository>((ref) => SupportApiRepository(ref.watch(apiClientProvider)));

final grievancesProvider = FutureProvider.autoDispose<List<Grievance>>((ref) => ref.watch(supportRepositoryProvider).grievances());
final grievanceThreadProvider =
    FutureProvider.autoDispose.family<GrievanceThread, String>((ref, id) => ref.watch(supportRepositoryProvider).grievance(id));
final consentsProvider = FutureProvider.autoDispose<List<ConsentItem>>((ref) => ref.watch(supportRepositoryProvider).consents());
final dataRequestsProvider = FutureProvider.autoDispose<List<DataRequest>>((ref) => ref.watch(supportRepositoryProvider).dataRequests());
final userPrefsProvider = FutureProvider.autoDispose<UserPrefs>((ref) => ref.watch(supportRepositoryProvider).prefs());
final grievanceOfficerProvider = FutureProvider.autoDispose<GrievanceOfficer?>((ref) => ref.watch(supportRepositoryProvider).officer());
