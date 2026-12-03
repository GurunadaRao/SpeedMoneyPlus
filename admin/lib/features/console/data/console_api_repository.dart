import '../../../core/network/api_client.dart';
import '../domain/console_models.dart';
import '../domain/console_repository.dart';

/// `/api/admin/overview` and `/api/admin/notifications` over HTTP.
class ConsoleApiRepository implements ConsoleRepository {
  ConsoleApiRepository(this._api);

  final ApiClient _api;

  @override
  Future<AdminOverview> overview() async => AdminOverview.fromJson(await _api.get('/api/admin/overview'));

  @override
  Future<AdminKpis> kpis() async => AdminKpis.fromJson(await _api.get('/api/admin/analytics/kpis'));

  @override
  Future<NotificationFeed> notifications() async => NotificationFeed.fromJson(await _api.get('/api/admin/notifications'));

  @override
  Future<void> markRead({List<String>? ids, bool all = false}) async {
    await _api.post('/api/admin/notifications/read', body: all ? {'all': true} : {'ids': ids});
  }
}
