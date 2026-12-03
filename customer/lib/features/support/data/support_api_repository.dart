import '../../../core/network/api_client.dart';
import '../domain/support_models.dart';
import '../domain/support_repository.dart';

/// [SupportRepository] over the SpeedMoney server.
class SupportApiRepository implements SupportRepository {
  SupportApiRepository(this._api);

  final ApiClient _api;

  List<Map<String, dynamic>> _list(Map<String, dynamic> res, String key) =>
      (res[key] as List? ?? const []).map((e) => (e as Map).cast<String, dynamic>()).toList();

  @override
  Future<List<Grievance>> grievances() async => _list(await _api.get('/api/me/grievances'), 'grievances').map(Grievance.fromJson).toList();

  @override
  Future<GrievanceThread> grievance(String id) async {
    final res = await _api.get('/api/me/grievances/$id');
    return GrievanceThread(
      grievance: Grievance.fromJson((res['grievance'] as Map).cast<String, dynamic>()),
      messages: _list(res, 'messages').map(GrievanceMessage.fromJson).toList(),
    );
  }

  @override
  Future<Grievance> fileGrievance({
    required GrievanceCategory category,
    required String subject,
    required String description,
    String? loanId,
    required String idempotencyKey,
  }) async =>
      Grievance.fromJson(await _api.post(
        '/api/me/grievances',
        idempotencyKey: idempotencyKey,
        body: {'category': category.wire, 'subject': subject, 'description': description, 'loanId': ?loanId},
      ));

  @override
  Future<void> reply(String id, String text) => _api.post('/api/me/grievances/$id/messages', body: {'text': text});

  @override
  Future<void> rate(String id, int rating) => _api.post('/api/me/grievances/$id/rating', body: {'rating': rating});

  @override
  Future<List<ConsentItem>> consents() async => _list(await _api.get('/api/me/consents'), 'consents').map(ConsentItem.fromJson).toList();

  @override
  Future<void> setConsent(String purpose, {required bool granted}) => _api.put('/api/me/consents/$purpose', body: {'granted': granted});

  @override
  Future<List<DataRequest>> dataRequests() async => _list(await _api.get('/api/me/data-requests'), 'requests').map(DataRequest.fromJson).toList();

  @override
  Future<DataRequest> requestData(String type, {String? details}) async =>
      DataRequest.fromJson(await _api.post('/api/me/data-requests', body: {'type': type, 'details': ?details}));

  @override
  Future<UserPrefs> prefs() async => UserPrefs.fromJson(await _api.get('/api/me/preferences'));

  @override
  Future<UserPrefs> savePrefs(UserPrefs prefs) async => UserPrefs.fromJson(await _api.put('/api/me/preferences', body: prefs.toJson()));

  @override
  Future<GrievanceOfficer?> officer() async => GrievanceOfficer.tryParse((await _api.get('/api/config'))['grievanceOfficer']);
}
