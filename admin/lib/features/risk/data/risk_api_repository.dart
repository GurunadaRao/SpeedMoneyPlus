import '../../../core/network/api_client.dart';
import '../domain/risk_models.dart';

List<Map<String, dynamic>> _list(Map<String, dynamic> body, String key) =>
    (body[key] as List? ?? const []).map((e) => (e as Map).cast<String, dynamic>()).toList();

class RiskApiRepository implements RiskRepository {
  RiskApiRepository(this._api);
  final ApiClient _api;

  @override
  Future<RiskAssessment?> assessment(String loanId) async {
    try {
      return RiskAssessment.fromJson(await _api.get('/api/admin/loans/$loanId/risk'));
    } on ApiException catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  @override
  Future<RiskAssessment> runAssessment(String loanId) async => RiskAssessment.fromJson(await _api.post('/api/admin/loans/$loanId/risk/run'));

  @override
  Future<List<WatchEntry>> watchlist({bool active = true}) async =>
      _list(await _api.get('/api/admin/watchlist', query: {'active': '$active'}), 'entries').map(WatchEntry.fromJson).toList();

  @override
  Future<void> addWatch({required String kind, required String value, required String action, required String reason}) async {
    await _api.post('/api/admin/watchlist', body: {'kind': kind, 'value': value, 'action': action, 'reason': reason});
  }

  @override
  Future<void> removeWatch(String fp, String reason) async {
    await _api.post('/api/admin/watchlist/$fp/remove', body: {'reason': reason});
  }

  @override
  Future<List<Chargeback>> chargebacks({String? status}) async =>
      _list(await _api.get('/api/admin/chargebacks', query: {'status': ?status}), 'chargebacks').map(Chargeback.fromJson).toList();

  @override
  Future<void> openChargeback(String paymentId, {required String reason, required String reference}) async {
    await _api.post('/api/admin/payments/$paymentId/chargeback', body: {'reason': reason, 'reference': reference});
  }

  @override
  Future<void> resolveChargeback(String id, {required String outcome, String? note}) async {
    await _api.post('/api/admin/chargebacks/$id/resolve', body: {'outcome': outcome, if (note != null && note.isNotEmpty) 'note': note});
  }
}
