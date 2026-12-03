import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../data/finance_ops_api_repository.dart';
import '../domain/finance_ops_models.dart';
import '../domain/finance_ops_repository.dart';

/// The only place the concrete repository is chosen; override in tests with a fake.
final financeOpsRepositoryProvider = Provider<FinanceOpsRepository>((ref) => FinanceOpsApiRepository(ref.watch(apiClientProvider)));

final adjustmentsProvider = FutureProvider.autoDispose.family<List<Adjustment>, String?>(
  (ref, status) => ref.watch(financeOpsRepositoryProvider).adjustments(status: status),
  retry: (_, _) => null,
);

final paymentReviewsProvider = FutureProvider.autoDispose<PaymentReviews>(
  (ref) => ref.watch(financeOpsRepositoryProvider).paymentReviews(),
  retry: (_, _) => null,
);
