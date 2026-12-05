import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../domain/analytics_models.dart';

/// Read-only analytics (`/api/admin/analytics/*`). Throws `ApiException` on failure.
abstract interface class AnalyticsRepository {
  Future<AnalyticsOverview> overview({required String from, required String to, String? productId});
}

class AnalyticsApiRepository implements AnalyticsRepository {
  AnalyticsApiRepository(this._api);
  final ApiClient _api;

  @override
  Future<AnalyticsOverview> overview({required String from, required String to, String? productId}) async =>
      AnalyticsOverview.fromJson(await _api.get('/api/admin/analytics/overview', query: {'from': from, 'to': to, 'productId': ?productId}));
}

final analyticsRepositoryProvider = Provider<AnalyticsRepository>((ref) => AnalyticsApiRepository(ref.watch(apiClientProvider)));

/// One filter = one request; the record's value equality makes the same filter reuse its answer.
typedef AnalyticsFilter = ({String from, String to, String? productId});

final analyticsOverviewProvider = FutureProvider.autoDispose.family<AnalyticsOverview, AnalyticsFilter>(
  (ref, f) => ref.watch(analyticsRepositoryProvider).overview(from: f.from, to: f.to, productId: f.productId),
  retry: (_, _) => null,
);
