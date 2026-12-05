import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../domain/terms_models.dart';

/// Where the Terms text comes from. The screen depends on this, never on HTTP (override it in tests).
abstract class TermsRepository {
  Future<TermsDocument> terms();
}

class TermsApiRepository implements TermsRepository {
  TermsApiRepository(this._api);

  final ApiClient _api;

  @override
  Future<TermsDocument> terms() async => TermsDocument.fromJson(await _api.get('/api/terms', authenticated: false));
}

final termsRepositoryProvider = Provider<TermsRepository>((ref) => TermsApiRepository(ref.watch(apiClientProvider)));

/// No automatic retry (Riverpod 3 would keep the spinner up through a long back-off): a failure shows Retry at once.
final termsProvider = FutureProvider<TermsDocument>(
  (ref) => ref.watch(termsRepositoryProvider).terms(),
  retry: (_, _) => null,
);
