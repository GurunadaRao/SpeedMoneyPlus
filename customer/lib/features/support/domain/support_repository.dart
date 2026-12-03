import 'support_models.dart';

/// The customer's help, privacy and settings API (`/api/me/*`). Implementations must surface server refusals as
/// `ApiException` with the server's code, and must not invent state of their own.
abstract interface class SupportRepository {
  Future<List<Grievance>> grievances();
  Future<GrievanceThread> grievance(String id);

  /// [idempotencyKey] stays the same when the customer retries the same submission, so a retry never files twice.
  Future<Grievance> fileGrievance({
    required GrievanceCategory category,
    required String subject,
    required String description,
    String? loanId,
    required String idempotencyKey,
  });
  Future<void> reply(String id, String text);
  Future<void> rate(String id, int rating);

  Future<List<ConsentItem>> consents();
  Future<void> setConsent(String purpose, {required bool granted});

  Future<List<DataRequest>> dataRequests();
  Future<DataRequest> requestData(String type, {String? details});

  Future<UserPrefs> prefs();
  Future<UserPrefs> savePrefs(UserPrefs prefs);

  Future<GrievanceOfficer?> officer();
}
