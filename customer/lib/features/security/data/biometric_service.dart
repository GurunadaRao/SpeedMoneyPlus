import 'package:local_auth/local_auth.dart';

/// What the device can do and the system prompt. Platform-only; no app state.
///
/// Every call treats *any* failure as "not available / not confirmed". That includes platforms where
/// local_auth has no implementation at all (Flutter web throws MissingPluginException/UnimplementedError),
/// so the app degrades to "no biometrics" instead of crashing.
class BiometricService {
  BiometricService([LocalAuthentication? auth]) : _auth = auth ?? LocalAuthentication();

  final LocalAuthentication _auth;

  /// True when the device has a usable biometric or screen-lock credential.
  Future<bool> get isAvailable async {
    try {
      return await _auth.isDeviceSupported() && (await _auth.canCheckBiometrics || (await _auth.getAvailableBiometrics()).isNotEmpty);
    } catch (_) {
      return false;
    }
  }

  Future<List<BiometricType>> get types async {
    try {
      return await _auth.getAvailableBiometrics();
    } catch (_) {
      return const [];
    }
  }

  /// Shows the system prompt. Not enrolled, locked out, cancelled, unsupported → simply "not confirmed".
  Future<bool> authenticate(String reason) async {
    try {
      return await _auth.authenticate(localizedReason: reason);
    } catch (_) {
      return false;
    }
  }
}
