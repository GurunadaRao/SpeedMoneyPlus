/// Why a phone number is being verified. The server binds each proof to its purpose, so a code earned to reset a
/// password can never be spent on creating an account (or the other way round).
enum OtpPurpose {
  register,
  reset;

  String get wire => name;
}

/// Customer authentication. Sign-in is email + password (Firebase, on the device). Creating an account and
/// resetting a password both need a verified mobile number; the server decides trust, the client only carries
/// codes and proofs. Implemented over HTTP in `data/`, replaceable in tests.
abstract interface class AuthRepository {
  /// Email + password sign-in. Throws an [ApiException] with a user-ready message (`INVALID_CREDENTIALS`,
  /// `ACCOUNT_DISABLED`, `TOO_MANY_ATTEMPTS`, `NETWORK`, `SIGN_IN_TIMEOUT`); never leaks Firebase types.
  /// A signed-in account that is not a customer (staff) is signed out again and reported as `INVALID_CREDENTIALS`.
  Future<void> signInWithPassword(String email, String password);

  /// Sends an OTP to a 10-digit Indian mobile number; returns the challenge id used by verify/resend.
  /// `PHONE_IN_USE` (register) / `USER_NOT_FOUND` (reset) are answered *before* any SMS is sent.
  Future<String> startPhoneOtp(String mobile, OtpPurpose purpose);

  Future<void> resendPhoneOtp(String proofId);

  /// Verifies the code; returns the single-use phone proof.
  Future<String> verifyPhoneOtp(String proofId, String otp);

  /// Sends an OTP to [email], tied to a verified [phoneProof]; returns the challenge id.
  Future<String> startEmailOtp(String phoneProof, String email);

  Future<void> resendEmailOtp(String proofId);

  /// Verifies the code; returns the single-use email proof.
  Future<String> verifyEmailOtp(String proofId, String otp);

  /// Creates the account from both proofs and signs the device in. Safe to repeat after a dropped response:
  /// the server hands back the same account instead of rejecting the already-used proofs.
  Future<void> register({required String phoneProof, required String emailProof, required String password});

  /// Sets a new password with a verified `reset` phone proof; returns the account email so the app can sign in.
  Future<String> resetPassword({required String phoneProof, required String newPassword});

  /// Forgot password → "Skip & sign in": the verified `reset` phone proof signs the owner in, password unchanged.
  Future<void> signInWithResetProof(String phoneProof);
}
