import 'onboarding_models.dart';

/// Server-backed onboarding steps. Every step returns the status the *server* moved to.
abstract interface class OnboardingRepository {
  Future<OnboardingSnapshot> fetchState();

  Future<OnboardingStatus> submitProfile(ProfileInput input);

  Future<OnboardingStatus> submitAddress(AddressInput input);

  Future<OnboardingStatus> submitBiometric({required bool enabled});

  /// Final atomic step; sends technical device info (PII-free).
  Future<OnboardingStatus> finalize(Map<String, dynamic> device);
}
