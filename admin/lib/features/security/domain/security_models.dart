class TwoFactorStatus {
  const TwoFactorStatus({required this.enabled, required this.recoveryCodesLeft});
  final bool enabled;
  final int recoveryCodesLeft;

  factory TwoFactorStatus.fromJson(Map<String, dynamic> j) => TwoFactorStatus(enabled: j['enabled'] == true, recoveryCodesLeft: (j['recoveryCodesLeft'] as num?)?.toInt() ?? 0);
}

/// Shown once while setting up: the secret to type into an authenticator app (or the otpauth link behind its QR code).
class TwoFactorSetup {
  const TwoFactorSetup({required this.secret, required this.otpauthUri});
  final String secret;
  final String otpauthUri;
}

class StaffMember {
  const StaffMember({required this.id, required this.email, required this.name, required this.role, required this.status});
  final String id;
  final String email;
  final String name;
  final String role;
  final String status;

  factory StaffMember.fromJson(Map<String, dynamic> j) => StaffMember(
        id: j['adminId'] as String? ?? '',
        email: j['email'] as String? ?? '',
        name: j['name'] as String? ?? '',
        role: j['role'] as String? ?? '',
        status: j['status'] as String? ?? '',
      );
}

/// The signed-in admin's two-factor sign-in, and (super admin) resetting a colleague's.
abstract interface class SecurityRepository {
  Future<TwoFactorStatus> status();
  Future<TwoFactorSetup> setup();

  /// Confirms setup with a first code; returns the one-time recovery codes (shown once).
  Future<List<String>> enable(String code);

  /// Needs a current 6-digit [code] or a [recoveryCode].
  Future<void> disable({String? code, String? recoveryCode});
  Future<List<StaffMember>> staff();
  Future<void> resetTwoFactor(String adminId, String reason);
}
