import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../data/catalog_api_repository.dart';
import '../domain/catalog_models.dart';
import '../domain/catalog_repository.dart';

/// The only place the concrete repository is chosen; override in tests with a fake.
final catalogRepositoryProvider = Provider<CatalogRepository>((ref) => CatalogApiRepository(ref.watch(apiClientProvider)));

final productsProvider = FutureProvider.autoDispose<List<LoanProduct>>(
  (ref) => ref.watch(catalogRepositoryProvider).products(),
  retry: (_, _) => null,
);

final chargesProvider = FutureProvider.autoDispose<List<LoanCharge>>(
  (ref) => ref.watch(catalogRepositoryProvider).charges(),
  retry: (_, _) => null,
);
