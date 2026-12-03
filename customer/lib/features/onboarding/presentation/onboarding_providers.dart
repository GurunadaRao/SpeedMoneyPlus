import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/state/app_state.dart';
import '../../device/data/device_repository.dart';
import '../data/onboarding_api_repository.dart';
import '../domain/onboarding_models.dart';
import '../domain/onboarding_repository.dart';

final onboardingRepositoryProvider = Provider<OnboardingRepository>(
  (ref) => OnboardingApiRepository(ref.watch(apiClientProvider), ref.watch(deviceRepositoryProvider)),
);

/// Client mirror of the server's onboarding state. `null` = signed out. Each action calls the server and
/// then adopts the status the server returned — it never computes the next step itself.
class OnboardingNotifier extends AsyncNotifier<OnboardingSnapshot?> {
  OnboardingRepository get _repo => ref.read(onboardingRepositoryProvider);

  @override
  Future<OnboardingSnapshot?> build() async {
    final user = ref.watch(authStateProvider).asData?.value;
    if (user == null) return null;
    return _repo.fetchState();
  }

  void _adopt(OnboardingStatus status, {String? email}) {
    final current = state.value;
    if (current != null) state = AsyncData(current.copyWith(status: status, email: email));
  }

  /// Re-sync with the server (after an out-of-order error, or from the error screen).
  void refresh() => ref.invalidateSelf();

  Future<void> submitProfile(ProfileInput input) async => _adopt(await _repo.submitProfile(input));

  Future<void> submitAddress(AddressInput input) async => _adopt(await _repo.submitAddress(input));

  Future<void> submitBiometric({required bool enabled}) async => _adopt(await _repo.submitBiometric(enabled: enabled));

  Future<void> finalize({required bool biometricCapable, required bool biometricEnabled}) async {
    final device = await ref.read(deviceRepositoryProvider).describe(
          biometricCapable: biometricCapable,
          biometricEnabled: biometricEnabled,
        );
    _adopt(await _repo.finalize(device));
  }
}

final onboardingProvider = AsyncNotifierProvider<OnboardingNotifier, OnboardingSnapshot?>(OnboardingNotifier.new);
