import '../../../core/network/api_client.dart';
import '../domain/config_models.dart';

class ConfigApiRepository implements ConfigRepository {
  ConfigApiRepository(this._api);
  final ApiClient _api;
  static const _base = '/api/admin/config';

  @override
  Future<AppConfigState> config() async => AppConfigState.fromJson(await _api.get(_base));

  @override
  Future<LendingPolicy> lendingPolicy() async => LendingPolicy.fromJson(await _api.get('$_base/lending-policy'));

  @override
  Future<List<JobState>> jobs() async =>
      ((await _api.get('/api/admin/system/jobs'))['jobs'] as List? ?? const []).map((e) => JobState.fromJson((e as Map).cast<String, dynamic>())).toList();

  @override
  Future<void> setFlag(String name, {required bool enabled, required String reason}) async {
    await _api.put('$_base/flags/$name', body: {'enabled': enabled, 'reason': reason});
  }

  @override
  Future<void> setMinVersion(String app, String version, String reason) async {
    await _api.put('$_base/min-version', body: {'app': app, 'version': version, 'reason': reason});
  }

  @override
  Future<void> setOfficer(OfficerInfo o, String reason) async {
    await _api.put('$_base/grievance-officer', body: {'name': o.name, 'email': o.email, 'phone': o.phone, 'address': o.address, if (o.hours != null && o.hours!.isNotEmpty) 'hours': o.hours, 'reason': reason});
  }

  @override
  Future<void> setLateFee({required bool enabled, required int graceDays, required int flatPaise, required int capPaise, required String reason}) async {
    await _api.put('$_base/lending-policy', body: {
      'lateFee': {'enabled': enabled, 'graceDays': graceDays, 'flatPaise': flatPaise, 'capPaise': capPaise},
      'reason': reason,
    });
  }

  @override
  Future<void> setEmiDates({required int monthlyDay, required List<int> biweeklyDays, required String reason}) async {
    await _api.put('$_base/lending-policy', body: {
      'emiDates': {'monthlyDay': monthlyDay, 'biweeklyDays': biweeklyDays},
      'reason': reason,
    });
  }
}
