import '../../../core/network/api_client.dart';
import '../domain/statement_models.dart';
import '../domain/statement_repository.dart';

class StatementApiRepository implements StatementRepository {
  StatementApiRepository(this._api);
  final ApiClient _api;

  @override
  Future<LoanStatement> statement(String loanId) async => LoanStatement.fromJson(await _api.get('/api/loans/$loanId/statement'));
}
