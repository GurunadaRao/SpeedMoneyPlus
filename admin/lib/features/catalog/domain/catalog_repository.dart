import 'catalog_models.dart';

/// Loan products and charges. Screens depend on this interface only; HTTP lives in `data/`. Methods throw `ApiException`.
abstract interface class CatalogRepository {
  Future<List<LoanProduct>> products();
  Future<LoanProduct> createProduct(ProductDraft draft);
  Future<LoanProduct> updateProduct(String productId, ProductDraft draft, {required int expectedVersion});

  Future<List<LoanCharge>> charges();

  /// Creates the charge when [expectedVersion] is null, otherwise updates it from that version.
  Future<LoanCharge> saveCharge(String code, {required String label, required String type, required int value, required bool active, int? expectedVersion});
}
