import 'package:flutter/foundation.dart';
import 'package:sm_customer/app/router/app_router.dart';
import 'package:sm_customer/core/utils/vmf_id_generator.dart';
import 'package:sm_customer/features/auth/data/models/user_model.dart';
import 'package:sm_customer/features/auth/domain/entities/user_entity.dart';
import 'package:sm_customer/features/auth/domain/entities/otp_types.dart';
import 'package:sm_customer/features/auth/domain/repositories/auth_repository.dart';
import 'package:sm_customer/features/auth/domain/usecases/login_usecase.dart';
import 'package:sm_customer/features/auth/domain/usecases/register_usecase.dart';
import 'package:sm_customer/features/auth/domain/usecases/send_otp_usecase.dart';
import 'package:sm_customer/features/auth/domain/usecases/verify_otp_usecase.dart';

enum AuthStatus { initial, loading, authenticated, unauthenticated, error }

class AuthViewModel extends ChangeNotifier {
  final SendOtpUseCase _sendOtpUseCase;
  final VerifyOtpUseCase? _verifyOtpUseCase;
  final RegisterUseCase _registerUseCase;
  final LoginUseCase? _loginUseCase;
  final AuthRepository _authRepository;

  AuthViewModel({
    required SendOtpUseCase sendOtpUseCase,
    VerifyOtpUseCase? verifyOtpUseCase,
    required RegisterUseCase registerUseCase,
    required AuthRepository authRepository,
    LoginUseCase? loginUseCase,
  }) : _sendOtpUseCase = sendOtpUseCase,
       _verifyOtpUseCase = verifyOtpUseCase,
       _registerUseCase = registerUseCase,
       _loginUseCase = loginUseCase,
       _authRepository = authRepository;

  AuthStatus _status = AuthStatus.initial;
  UserEntity? _currentUser;
  String? _errorMessage;
  AuthStatus get status => _status;
  UserEntity? get currentUser => _currentUser;
  String? get errorMessage => _errorMessage;
  bool get isLoading => _status == AuthStatus.loading;
  bool get isAuthenticated =>
      _status == AuthStatus.authenticated && _currentUser != null;

  /// Re-reads the signed-in profile without flipping the whole app into a loading state.
  Future<void> refreshSession() async {
    final existing = await _authRepository.getCurrentUser();
    if (existing == null) return;
    _currentUser = existing;
    notifyListeners();
  }

  /// Check and restore existing Firebase user session on app launch.
  Future<void> checkAuthSession() async {
    _status = AuthStatus.loading;
    notifyListeners();
    try {
      final existingUser = await _authRepository.getCurrentUser();
      if (existingUser != null) {
        _currentUser = existingUser;
        _status = AuthStatus.authenticated;
        _errorMessage = null;
        notifyListeners();
      } else {
          _status = AuthStatus.unauthenticated;
        _errorMessage = null;
        notifyListeners();
      }
    } catch (e) {
      _currentUser = null;
      _status = AuthStatus.unauthenticated;
      _errorMessage = null;
      notifyListeners();
    }
  }

  Future<bool?> isMobileRegistered(String mobileNumber) =>
      _authRepository.isMobileRegistered(mobileNumber);

  Future<bool?> isEmailRegistered(String email) => _authRepository.isEmailRegistered(email);

  Future<EmailCheckResult> checkEmailStatus(String email) => _authRepository.checkEmailStatus(email);

  Future<bool> signOutIfRegistered() => _authRepository.signOutIfRegistered();

  Future<bool> sendOtp(String mobileNumber, {OtpPurpose purpose = OtpPurpose.login}) async {
    _setLoading();
    try {
      await _sendOtpUseCase(SendOtpParams(mobileNumber: mobileNumber, purpose: purpose));
      _status = AuthStatus.initial;
      _errorMessage = null;
      notifyListeners();
      return true;
    } catch (e) {
      _setError(_formatErrorMessage(e));
      return false;
    }
  }

  Future<bool> verifyOtp(String mobileNumber, String otp) async {
    _setLoading();
    try {
      final user = _verifyOtpUseCase != null
          ? await _verifyOtpUseCase(
              VerifyOtpParams(mobileNumber: mobileNumber, otp: otp),
            )
          : await _authRepository.verifyOtp(
              mobileNumber: mobileNumber,
              otp: otp,
            );
      _currentUser = user;
      _status = AuthStatus.authenticated;
      _errorMessage = null;
      notifyListeners();
      return true;
    } catch (e) {
      _setError(_formatErrorMessage(e));
      return false;
    }
  }

  /// Verifies OTP for the registration wizard without authenticating the global session
  Future<bool> verifyRegistrationOtp(String mobileNumber, String otp) async {
    _setLoading();
    try {
      final success = await _authRepository.verifyRegistrationOtp(
        mobileNumber: mobileNumber,
        otp: otp,
      );
      _status = AuthStatus.initial;
      _errorMessage = null;
      notifyListeners();
      return success;
    } catch (e) {
      _setError(_formatErrorMessage(e));
      return false;
    }
  }

  /// Sends a 6-digit OTP to the customer's Gmail/Email via MSG91
  Future<bool> sendEmailOtp(String email) async {
    _setLoading();
    try {
      final success = await _authRepository.sendEmailOtp(email);
      _status = AuthStatus.initial;
      _errorMessage = null;
      notifyListeners();
      return success;
    } catch (e) {
      _setError(_formatErrorMessage(e));
      return false;
    }
  }

  /// Verifies the 6-digit Gmail/Email OTP with MSG91
  Future<bool> verifyEmailOtp(String email, String otp) async {
    _setLoading();
    try {
      final success = await _authRepository.verifyEmailOtp(email: email, otp: otp);
      _status = AuthStatus.initial;
      _errorMessage = null;
      notifyListeners();
      return success;
    } catch (e) {
      _setError(_formatErrorMessage(e));
      return false;
    }
  }

  /// Resends the email OTP via MSG91
  Future<bool> resendEmailOtp() async {
    try {
      return await _authRepository.resendEmailOtp();
    } catch (e) {
      _setError(_formatErrorMessage(e));
      return false;
    }
  }

  Future<bool> register({
    required String firstName,
    required String lastName,
    String? fullName,
    required String mobileNumber,
    required String email,
    required String password,
    String? dob,
  }) async {
    _setLoading();
    try {
      final user = await _registerUseCase(
        RegisterParams(
          firstName: firstName,
          lastName: lastName,
          fullName: fullName,
          mobileNumber: mobileNumber,
          email: email,
          password: password,
          dob: dob,
        ),
      );
      _currentUser = user;
      _status = AuthStatus.authenticated;
      _errorMessage = null;
      notifyListeners();
      return true;
    } catch (e) {
      _setError(_formatErrorMessage(e));
      return false;
    }
  }

  Future<bool> login(String email, String password) async {
    _setLoading();
    try {
      final user =
          _loginUseCase != null
              ? await _loginUseCase(
                LoginParams(email: email, password: password),
              )
              : await _authRepository.loginWithPassword(
                email: email,
                password: password,
              );
      _currentUser = user;
      _status = AuthStatus.authenticated;
      _errorMessage = null;
      notifyListeners();
      return true;
    } catch (e) {
      _setError(_formatErrorMessage(e));
      return false;
    }
  }

  /// Step 1: Send Phone OTP for password reset
  Future<bool> sendResetPasswordOtp(String mobileNumber) async {
    _setLoading();
    try {
      await _authRepository.sendOtp(mobileNumber: mobileNumber, purpose: OtpPurpose.reset);
      _status = AuthStatus.initial;
      _errorMessage = null;
      notifyListeners();
      return true;
    } catch (e) {
      _setError(_formatErrorMessage(e));
      return false;
    }
  }

  /// Step 2: Verify 6-digit OTP to establish session for password reset
  Future<bool> verifyResetPasswordOtp(String mobileNumber, String otp) async {
    _setLoading();
    try {
      final success = await _authRepository.verifyResetOtp(
        mobileNumber: mobileNumber,
        otp: otp,
      );
      _status = AuthStatus.initial;
      _errorMessage = null;
      notifyListeners();
      return success;
    } catch (e) {
      _setError(_formatErrorMessage(e));
      return false;
    }
  }

  /// Step 3 (alternative): skip changing the password and sign in with the verified OTP.
  Future<bool> signInAfterReset(String mobileNumber) async {
    _setLoading();
    try {
      _currentUser = await _authRepository.signInWithResetProof(mobileNumber: mobileNumber);
      _status = AuthStatus.authenticated;
      _errorMessage = null;
      notifyListeners();
      return true;
    } catch (e) {
      _setError(_formatErrorMessage(e));
      return false;
    }
  }

  /// Step 3: Update password and keep the user signed in so they continue directly into the app.
  Future<bool> setNewPassword(
    String newPassword, {
    String? email,
    String? mobileNumber,
  }) async {
    _setLoading();
    try {
      final targetEmail = email ?? _currentUser?.email;
      final targetMobile = mobileNumber ?? _currentUser?.mobileNumber;
      await _authRepository.updatePassword(
        newPassword,
        email: targetEmail,
        mobileNumber: targetMobile,
      );
      _currentUser ??= await _authRepository.getCurrentUser();
      _status = AuthStatus.authenticated;
      _errorMessage = null;
      notifyListeners();
      return true;
    } catch (e) {
      _setError(_formatErrorMessage(e));
      return false;
    }
  }

  /// Completes onboarding. The profile is saved first; only when that succeeds does the app move
  /// on, so a failed save can never leave the user "onboarded" on screen but not in the database.
  Future<bool> completeOnboarding({
    String? fullName,
    String? firstName,
    String? lastName,
    String? email,
    KycProfileEntity? kyc,
    EmploymentProfileEntity? employment,
  }) async {
    final current = _currentUser;
    if (current == null || current.id.isEmpty) {
      debugPrint('completeOnboarding called without a signed-in user');
      return false;
    }
    final typedName = fullName?.trim() ?? '';
    final name = typedName.isNotEmpty ? typedName : current.fullName.trim();
    if (name.isEmpty || name == 'Applicant') {
      _reportError('Please enter your full name to continue.');
      return false;
    }
    final typedEmail = email?.trim() ?? '';

    var mobile = current.mobileNumber;
    if (mobile.isEmpty) {
      try {
        final fresh = await _authRepository.getCurrentUser();
        if (fresh != null && fresh.mobileNumber.isNotEmpty) {
          mobile = fresh.mobileNumber;
        }
      } catch (_) {}
    }

    final currentKyc = current.kyc;
    final mergedKyc = kyc != null
        ? KycProfileEntity(
            dob: kyc.dob ?? currentKyc?.dob,
            gender: kyc.gender ?? currentKyc?.gender,
            panNumber: kyc.panNumber ?? currentKyc?.panNumber,
            panVerified: currentKyc?.panVerified ?? kyc.panVerified,
            panHolderName: kyc.panHolderName ?? currentKyc?.panHolderName,
            aadhaarMasked: kyc.aadhaarMasked ?? currentKyc?.aadhaarMasked,
            isKycVerified: currentKyc?.isKycVerified ?? kyc.isKycVerified,
            addressLine: kyc.addressLine ?? currentKyc?.addressLine,
            city: kyc.city ?? currentKyc?.city,
            state: kyc.state ?? currentKyc?.state,
            pincode: kyc.pincode ?? currentKyc?.pincode,
          )
        : currentKyc;

    final resolvedFirst = (firstName != null && firstName.trim().isNotEmpty)
        ? firstName.trim()
        : current.computedFirstName;
    final resolvedLast = (lastName != null && lastName.trim().isNotEmpty)
        ? lastName.trim()
        : current.computedLastName;

    final updatedUser = UserModel(
      id: current.id,
      vmfUserId: current.vmfUserId ?? VmfIdGenerator.userId(),
      firstName: resolvedFirst,
      lastName: resolvedLast,
      mobileNumber: mobile,
      email: typedEmail.isNotEmpty ? typedEmail : current.email,
      photoUrl: current.photoUrl,
      role: current.role,
      accountStatus: current.accountStatus,
      kycStatus: KycStatus.submitted,
      onboardingStep: 4,
      onboardingStatus: OnboardingStatus.completed,
      onboardingCurrentStep: 2,
      completedOnboardingSteps: const [1, 2],
      // KYC is verified by an administrator after reviewing documents, never by the app.
      isKycVerified: current.isKycVerified,
      token: current.token,
      kyc: mergedKyc,
      employment: employment ?? current.employment,
      bankAccount: current.bankAccount,
      lendingSummary: current.lendingSummary,
      assignedAgentId: current.assignedAgentId,
      assignedAgentName: current.assignedAgentName,
      assignedAgentEmail: current.assignedAgentEmail,
      agentRemarks: current.agentRemarks,
    );

    try {
      await _authRepository.saveProfile(updatedUser, strict: true);
      await _authRepository.markOnboardingCompleted(current.id);
    } catch (e) {
      debugPrint('Could not save the onboarding profile to remote: $e');
      _reportError('Failed to complete onboarding: ${e.toString()}');
      _status = AuthStatus.error;
      notifyListeners();
      return false;
    }

    _currentUser = updatedUser;
    _status = AuthStatus.authenticated;
    _errorMessage = null;
    notifyListeners();
    AppRouter.refresh();
    return true;
  }

  /// Update and save complete user profile (Profile Edit screen)
  Future<bool> updateProfile({
    String? fullName,
    String? firstName,
    String? lastName,
    String? email,
    String? photoUrl,
    String? dob,
    String? gender,
    String? panNumber,
    String? aadhaarMasked,
    String? addressLine,
    String? city,
    String? state,
    String? pincode,
    String? employmentType,
    String? businessName,
    double? monthlyIncome,
    // True for the one-time, admin-approved edit: the profile and the request's `used` flag are
    // written in one batch, and a failure is reported instead of being swallowed.
    bool approvedEdit = false,
  }) async {
    if (_currentUser == null) return false;
    _setLoading();
    try {
      final resolvedFirst = (firstName != null && firstName.trim().isNotEmpty)
          ? firstName.trim()
          : (fullName != null && fullName.trim().isNotEmpty
              ? fullName.trim().split(RegExp(r'\s+')).first
              : _currentUser!.computedFirstName);
      final resolvedLast = (lastName != null && lastName.trim().isNotEmpty)
          ? lastName.trim()
          : (fullName != null && fullName.trim().isNotEmpty && fullName.trim().split(RegExp(r'\s+')).length > 1
              ? fullName.trim().split(RegExp(r'\s+')).sublist(1).join(' ')
              : _currentUser!.computedLastName);
      final validName = '$resolvedFirst $resolvedLast'.trim().isNotEmpty
          ? '$resolvedFirst $resolvedLast'.trim()
          : _currentUser!.fullName;

      final updatedKyc = KycProfileEntity(
        dob: dob ?? _currentUser!.kyc?.dob,
        gender: gender ?? _currentUser!.kyc?.gender,
        panNumber: panNumber ?? _currentUser!.kyc?.panNumber,
        panVerified: _currentUser!.kyc?.panVerified ?? false,
        panHolderName: _currentUser!.kyc?.panHolderName ?? validName,
        aadhaarMasked: aadhaarMasked ?? _currentUser!.kyc?.aadhaarMasked,
        isKycVerified: _currentUser!.kyc?.isKycVerified ?? false,
        addressLine: addressLine ?? _currentUser!.kyc?.addressLine,
        city: city ?? _currentUser!.kyc?.city,
        state: state ?? _currentUser!.kyc?.state,
        pincode: pincode ?? _currentUser!.kyc?.pincode,
      );

      final updatedEmployment = EmploymentProfileEntity(
        type: employmentType ?? _currentUser!.employment?.type ?? 'salaried',
        businessName: businessName ?? _currentUser!.employment?.businessName,
        monthlyIncome: monthlyIncome ?? _currentUser!.employment?.monthlyIncome ?? 0.0,
        vintageYears: _currentUser!.employment?.vintageYears ?? 1,
        udyamNumber: _currentUser!.employment?.udyamNumber,
      );

      final updatedUser = UserModel(
        id: _currentUser!.id,
        vmfUserId: _currentUser!.vmfUserId ?? VmfIdGenerator.userId(),
        firstName: resolvedFirst,
        lastName: resolvedLast,
        mobileNumber: _currentUser!.mobileNumber,
        email: email != null && email.trim().isNotEmpty ? email.trim() : _currentUser!.email,
        photoUrl: photoUrl ?? _currentUser!.photoUrl,
        role: _currentUser!.role,
        accountStatus: _currentUser!.accountStatus,
        onboardingStatus: _currentUser!.onboardingStatus,
        onboardingCurrentStep: _currentUser!.onboardingCurrentStep,
        completedOnboardingSteps: _currentUser!.completedOnboardingSteps,
        isKycVerified: _currentUser!.isKycVerified,
        token: _currentUser!.token,
        kyc: updatedKyc,
        employment: updatedEmployment,
        bankAccount: _currentUser!.bankAccount,
        lendingSummary: _currentUser!.lendingSummary,
      );

      if (approvedEdit) {
        try {
          await _authRepository.saveProfile(updatedUser, approvedEdit: true);
        } catch (e) {
          _setError(_formatErrorMessage(e));
          // The session is still good; only the save failed.
          _status = AuthStatus.authenticated;
          notifyListeners();
          return false;
        }
      }

      _currentUser = updatedUser;
      _status = AuthStatus.authenticated;
      notifyListeners();

      if (!approvedEdit) {
        try {
          await _authRepository.saveProfile(updatedUser);
        } catch (e) {
          debugPrint('Notice saving updated profile to Firestore: $e');
        }
      }
      return true;
    } catch (e) {
      _setError(_formatErrorMessage(e));
      return false;
    }
  }

  VoidCallback? onLogout;

  Future<void> logout() async {
    try {
      await _authRepository.logout();
    } catch (e) {
      debugPrint('Error during logout: $e');
    }
    try {
      onLogout?.call();
    } catch (e) {
      debugPrint('Error in onLogout callback: $e');
    }
    _currentUser = null;
    _status = AuthStatus.unauthenticated;
    _errorMessage = null;
    notifyListeners();
  }

  void _setLoading() {
    _status = AuthStatus.loading;
    _errorMessage = null;
    notifyListeners();
  }

  /// Reports a problem without touching the session: the user stays signed in.
  void _reportError(String message) {
    _errorMessage = message;
    notifyListeners();
  }

  void _setError(String message) {
    _status = AuthStatus.error;
    _errorMessage = message;
    notifyListeners();
  }

  String _formatErrorMessage(dynamic error) {
    final raw = error.toString();
    if (raw.contains('invalid-credential') ||
        raw.contains('user-not-found') ||
        raw.contains('wrong-password') ||
        raw.contains('INVALID_LOGIN_CREDENTIALS')) {
      return 'Invalid email or password. Please try again.';
    }
    if (raw.startsWith('Exception: ')) {
      return raw.substring(11);
    }
    return raw;
  }

  @override
  void notifyListeners() {
    super.notifyListeners();
    try {
      AppRouter.refresh();
    } catch (_) {}
  }
}
