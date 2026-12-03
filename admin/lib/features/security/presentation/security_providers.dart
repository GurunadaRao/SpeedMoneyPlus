import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../data/security_api_repository.dart';
import '../domain/security_models.dart';

final securityRepositoryProvider = Provider<SecurityRepository>((ref) => SecurityApiRepository(ref.watch(apiClientProvider)));

final twoFactorStatusProvider = FutureProvider.autoDispose<TwoFactorStatus>((ref) => ref.watch(securityRepositoryProvider).status(), retry: (_, _) => null);
final staffProvider = FutureProvider.autoDispose<List<StaffMember>>((ref) => ref.watch(securityRepositoryProvider).staff(), retry: (_, _) => null);
