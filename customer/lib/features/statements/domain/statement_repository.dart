import 'statement_models.dart';

/// Reads a loan's account statement. Kept apart from `LoanRepository` so statements can be swapped or faked alone.
abstract interface class StatementRepository {
  Future<LoanStatement> statement(String loanId);
}
