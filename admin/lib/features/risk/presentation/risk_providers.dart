import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../data/risk_api_repository.dart';
import '../domain/risk_models.dart';

/// The only place the concrete repository is chosen; override in tests with a fake.
final riskRepositoryProvider = Provider<RiskRepository>((ref) => RiskApiRepository(ref.watch(apiClientProvider)));

final riskAssessmentProvider =
    FutureProvider.autoDispose.family<RiskAssessment?, String>((ref, loanId) => ref.watch(riskRepositoryProvider).assessment(loanId), retry: (_, _) => null);

final watchlistProvider = FutureProvider.autoDispose<List<WatchEntry>>((ref) => ref.watch(riskRepositoryProvider).watchlist(), retry: (_, _) => null);

/// Status filter for the chargebacks list: null = all.
class ChargebackFilter extends Notifier<String?> {
  @override
  String? build() => null;
  void set(String? v) => state = v;
}

final chargebackFilterProvider = NotifierProvider<ChargebackFilter, String?>(ChargebackFilter.new);

final chargebacksProvider = FutureProvider.autoDispose<List<Chargeback>>(
  (ref) => ref.watch(riskRepositoryProvider).chargebacks(status: ref.watch(chargebackFilterProvider)),
  retry: (_, _) => null,
);
