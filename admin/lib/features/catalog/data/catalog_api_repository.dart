import '../../../core/network/api_client.dart';
import '../../loans/data/loans_api_repository.dart' show newIdempotencyKey;
import '../domain/catalog_models.dart';
import '../domain/catalog_repository.dart';

/// `/api/admin/loan-products` and `/api/admin/loan-charges` over HTTP.
class CatalogApiRepository implements CatalogRepository {
  CatalogApiRepository(this._api);

  final ApiClient _api;

  @override
  Future<List<LoanProduct>> products() async {
    final res = await _api.get('/api/admin/loan-products');
    return (res['products'] as List? ?? const []).map((p) => LoanProduct.fromJson((p as Map).cast<String, dynamic>())).toList();
  }

  @override
  Future<LoanProduct> createProduct(ProductDraft draft) async =>
      LoanProduct.fromJson(await _api.post('/api/admin/loan-products', body: draft.toJson(), headers: {'Idempotency-Key': newIdempotencyKey()}));

  @override
  Future<LoanProduct> updateProduct(String productId, ProductDraft draft, {required int expectedVersion}) async =>
      LoanProduct.fromJson(await _api.put('/api/admin/loan-products/$productId', body: draft.toJson(expectedVersion: expectedVersion)));

  @override
  Future<List<LoanCharge>> charges() async {
    final res = await _api.get('/api/admin/loan-charges');
    return (res['charges'] as List? ?? const []).map((c) => LoanCharge.fromJson((c as Map).cast<String, dynamic>())).toList();
  }

  @override
  Future<LoanCharge> saveCharge(String code, {required String label, required String type, required int value, required bool active, int? expectedVersion}) async =>
      LoanCharge.fromJson(await _api.put('/api/admin/loan-charges/$code', body: {'label': label, 'type': type, 'value': value, 'active': active, 'expectedVersion': ?expectedVersion}));
}
