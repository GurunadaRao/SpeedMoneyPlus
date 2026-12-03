import 'service_models.dart';

/// Customer-service work for admins: grievances and data-rights requests. Every method throws `ApiException` on failure.
abstract interface class ServiceRepository {
  Future<List<Grievance>> grievances({GrievanceStatus? status});
  Future<GrievanceThread> grievance(String id);
  Future<void> assign(String id, {required String assignee});
  Future<void> reply(String id, String text, {required bool internal});
  Future<void> resolve(String id, String resolution);
  Future<void> close(String id);

  Future<List<DataRequest>> dataRequests({String? status});

  /// Approving an erasure runs the real erasure on the server; if that is refused the request stays pending.
  Future<void> decideDataRequest(String id, {required bool approve, required String note});
}
