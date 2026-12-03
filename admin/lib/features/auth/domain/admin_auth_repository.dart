/// The signed-in admin as the server describes them. Never contains credentials.
class AdminProfile {
  const AdminProfile({
    required this.adminId,
    required this.email,
    required this.name,
    required this.role,
  });

  factory AdminProfile.fromJson(Map<String, dynamic> json) => AdminProfile(
        adminId: json['adminId'] as String,
        email: json['email'] as String,
        name: json['name'] as String,
        role: json['role'] as String,
      );

  final String adminId;
  final String email;
  final String name;
  final String role;
}

/// Email + password admin authentication. The server decides trust (hashing, lockout, status); the client
/// only carries the credentials once and then a Firebase session. Implemented over HTTP in `data/`,
/// replaceable in tests.
abstract interface class AdminAuthRepository {
  /// Verifies the credentials on the server, then signs the Firebase session in with the token it returns.
  /// Returns `null` when signed in, or a short-lived challenge token when the admin has two-step sign-in on
  /// (finish with [completeTwoFactor]).
  /// Throws [ApiException] (`INVALID_CREDENTIALS`, `ACCOUNT_DISABLED`, `RATE_LIMITED`, `NETWORK`, `SIGN_IN_*`).
  Future<String?> signIn({required String email, required String password});

  /// Second sign-in step: the 6-digit authenticator [code] or a one-time [recoveryCode] for [challengeToken].
  /// Throws [ApiException] (`INVALID_CODE` = retype; `INVALID_CHALLENGE` = expired or too many tries, sign in again).
  Future<void> completeTwoFactor({required String challengeToken, String? code, String? recoveryCode});

  /// The current admin's profile. Throws an [ApiException] with `isSessionEnded` when the server no longer
  /// accepts the session (logged out elsewhere, suspended, expired).
  Future<AdminProfile> currentProfile();

  /// Ends the session on the server (all devices of this admin). Best effort: the caller still signs out locally.
  Future<void> revokeSession();
}
