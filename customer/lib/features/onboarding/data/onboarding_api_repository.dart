import '../../../core/network/api_client.dart';
import '../../device/data/device_repository.dart';
import '../domain/onboarding_models.dart';
import '../domain/onboarding_repository.dart';

/// `/api/onboarding/*`. Step calls carry an `Idempotency-Key`; a retry of the
/// same user action (e.g. after a timeout) reuses its key so the server replays instead of rejecting.
class OnboardingApiRepository implements OnboardingRepository {
  OnboardingApiRepository(this._api, this._device);

  final ApiClient _api;
  final DeviceRepository _device;
  final Map<String, String> _keys = {};

  /// One key per (step, payload) until that call succeeds.
  String _key(String id) => _keys.putIfAbsent(id, ApiClient.newIdempotencyKey);

  Future<OnboardingStatus> _step(String step, Map<String, dynamic> body) async {
    final id = '$step|$body';
    final res = await _api.post('/api/onboarding/$step', body: body, idempotencyKey: _key(id));
    _keys.remove(id);
    return OnboardingStatus.parse(res['state'] as String?);
  }

  @override
  Future<OnboardingSnapshot> fetchState() async {
    final res = await _api.get('/api/onboarding/state');
    return OnboardingSnapshot(
      status: OnboardingStatus.parse(res['state'] as String?),
      phone: res['phone'] as String?,
      email: res['email'] as String?,
    );
  }

  @override
  Future<OnboardingStatus> submitProfile(ProfileInput input) => _step('profile', input.toJson());

  @override
  Future<OnboardingStatus> submitAddress(AddressInput input) => _step('address', input.toJson());

  @override
  Future<OnboardingStatus> submitBiometric({required bool enabled}) => _step('biometric', {'enabled': enabled});

  @override
  Future<OnboardingStatus> finalize(Map<String, dynamic> device) async {
    final body = {'device': device};
    final id = 'finalize|$body';
    final res = await _api.post('/api/onboarding/finalize', body: body, idempotencyKey: _key(id));
    _keys.remove(id);
    await _device.rememberDeviceId(res['deviceId'] as String?);
    return OnboardingStatus.parse(res['state'] as String?);
  }
}
