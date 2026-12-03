import '../../../core/network/api_client.dart';
import '../domain/service_models.dart';
import '../domain/service_repository.dart';

/// `/api/admin/grievances` and `/api/admin/data-requests` over HTTP.
class ServiceApiRepository implements ServiceRepository {
  ServiceApiRepository(this._api);
  final ApiClient _api;

  List<Map<String, dynamic>> _list(Map<String, dynamic> body, String key) =>
      (body[key] as List? ?? const []).map((e) => (e as Map).cast<String, dynamic>()).toList();

  @override
  Future<List<Grievance>> grievances({GrievanceStatus? status}) async =>
      _list(await _api.get('/api/admin/grievances', query: {if (status != null) 'status': status.wire}), 'grievances').map(Grievance.fromJson).toList();

  @override
  Future<GrievanceThread> grievance(String id) async => GrievanceThread.fromJson(await _api.get('/api/admin/grievances/$id'));

  @override
  Future<void> assign(String id, {required String assignee}) async {
    await _api.post('/api/admin/grievances/$id/assign', body: {'assignee': assignee});
  }

  @override
  Future<void> reply(String id, String text, {required bool internal}) async {
    await _api.post('/api/admin/grievances/$id/messages', body: {'text': text, 'internal': internal});
  }

  @override
  Future<void> resolve(String id, String resolution) async {
    await _api.post('/api/admin/grievances/$id/resolve', body: {'resolution': resolution});
  }

  @override
  Future<void> close(String id) async {
    await _api.post('/api/admin/grievances/$id/close', body: const {});
  }

  @override
  Future<List<DataRequest>> dataRequests({String? status}) async =>
      _list(await _api.get('/api/admin/data-requests', query: {'status': ?status}), 'requests').map(DataRequest.fromJson).toList();

  @override
  Future<void> decideDataRequest(String id, {required bool approve, required String note}) async {
    await _api.post('/api/admin/data-requests/$id/decide', body: {'approve': approve, 'note': note});
  }
}
