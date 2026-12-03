import '../../../core/network/api_client.dart';
import '../../ops_common/ops_common.dart';
import '../domain/audit_models.dart';

class AuditApiRepository implements AuditRepository {
  AuditApiRepository(this._api, this._text);
  final ApiClient _api;
  final TextFetcher _text;

  @override
  Future<AuditPage> page(AuditFilter filter, {int? cursor}) async {
    final body = await _api.get('/api/admin/audit', query: {...filter.toQuery(), 'limit': '50', if (cursor != null) 'cursor': '$cursor'});
    return AuditPage(
      events: (body['events'] as List? ?? const []).map((e) => AuditEvent.fromJson((e as Map).cast<String, dynamic>())).toList(),
      nextCursor: (body['nextCursor'] as num?)?.toInt(),
    );
  }

  @override
  Future<String> csv(AuditFilter filter) => _text.fetch('/api/admin/audit', query: {...filter.toQuery(), 'format': 'csv'});
}
