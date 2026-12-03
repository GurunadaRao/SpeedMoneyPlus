import '../../../core/network/api_client.dart';
import '../domain/security_models.dart';

class SecurityApiRepository implements SecurityRepository {
  SecurityApiRepository(this._api);
  final ApiClient _api;

  @override
  Future<TwoFactorStatus> status() async => TwoFactorStatus.fromJson(await _api.get('/api/admin/auth/2fa'));

  @override
  Future<TwoFactorSetup> setup() async {
    final j = await _api.post('/api/admin/auth/2fa/setup');
    return TwoFactorSetup(secret: j['secret'] as String? ?? '', otpauthUri: j['otpauthUri'] as String? ?? '');
  }

  @override
  Future<List<String>> enable(String code) async =>
      ((await _api.post('/api/admin/auth/2fa/enable', body: {'code': code}))['recoveryCodes'] as List? ?? const []).cast<String>();

  @override
  Future<void> disable({String? code, String? recoveryCode}) async {
    await _api.post('/api/admin/auth/2fa/disable', body: {'code': ?code, 'recoveryCode': ?recoveryCode});
  }

  @override
  Future<List<StaffMember>> staff() async =>
      ((await _api.get('/api/admin/staff'))['admins'] as List? ?? const []).map((e) => StaffMember.fromJson((e as Map).cast<String, dynamic>())).toList();

  @override
  Future<void> resetTwoFactor(String adminId, String reason) async {
    await _api.post('/api/admin/staff/$adminId/2fa/reset', body: {'reason': reason});
  }
}
