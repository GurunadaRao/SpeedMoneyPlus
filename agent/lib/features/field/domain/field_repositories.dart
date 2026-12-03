import 'field_models.dart';

/// Reads the agent's portfolio and records field visits. Implementations must surface server refusals as
/// `ApiException` with the server's code and never invent state of their own.
abstract interface class FieldRepository {
  Future<Portfolio> portfolio();
  Future<AgentLoan> loan(String loanId);
  Future<ContactHistory> history(String loanId);
  Future<FollowUps> followUps();

  /// [idempotencyKey] stays the same when the agent retries the same submission, so a retry never logs twice.
  Future<Visit> logVisit(VisitDraft draft, {required String idempotencyKey});
}

/// Targets, performance and the conduct acknowledgement.
abstract interface class PerformanceRepository {
  Future<Performance> performance({String? month});
  Future<Conduct> conduct();
  Future<Conduct> acknowledgeConduct(String version);
}

/// Money in the field: collecting from a customer and handing cash to the office.
abstract interface class CollectionRepository {
  Future<Collection> collect(CollectionDraft draft, {required String idempotencyKey});
  Future<Collection> collection(String collectionId);
  Future<List<Handover>> handovers();
  Future<Handover> submitHandover(int amountPaise, {String? note});
}

/// Sign-in and the signed-in agent.
abstract interface class AgentAuthRepository {
  Future<void> signIn(String email, String password);
  Future<AgentProfile> me();
  Future<void> signOut();
}
