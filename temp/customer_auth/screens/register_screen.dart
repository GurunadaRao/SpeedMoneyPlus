import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:sm_customer/app/theme/app_text_theme.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pinput/pinput.dart';
import 'package:provider/provider.dart';
import 'package:sm_customer/core/utils/app_toast.dart';
import 'package:sm_customer/features/auth/presentation/widgets/password_criteria_box.dart';
import 'package:sm_customer/features/auth/presentation/viewmodels/auth_viewmodel.dart';
import 'package:sm_customer/features/auth/presentation/viewmodels/biometric_security_viewmodel.dart';
import 'package:sm_customer/features/auth/domain/entities/user_entity.dart' show KycProfileEntity;
import 'package:sm_customer/features/auth/domain/entities/otp_types.dart';
import 'package:sm_customer/features/auth/domain/repositories/auth_repository.dart';
import 'package:sm_customer/features/onboarding/presentation/steps/section1_bio_data.dart';
import 'package:sm_customer/features/onboarding/presentation/steps/section2_gender_address.dart';

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  // Controllers for each step
  final TextEditingController _mobileController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _pinController = TextEditingController();

  // Step 4: name + date of birth (asked before the password)
  final _detailsFormKey = GlobalKey<FormState>();
  final _firstNameController = TextEditingController();
  final _lastNameController = TextEditingController();
  final _nameController = TextEditingController();
  final _dobController = TextEditingController();

  // Step 5: gender + address (before the password and the biometric choice)
  final _addressFormKey = GlobalKey<FormState>();
  final _addressController = TextEditingController();
  final _cityController = TextEditingController();
  final _pincodeController = TextEditingController();
  String? _gender;
  String? _state;

  // Focus Nodes
  final FocusNode _mobileFocusNode = FocusNode();
  final FocusNode _emailFocusNode = FocusNode();
  final FocusNode _passwordFocusNode = FocusNode();

  // State Variables
  int _currentStep = 0;
  bool _isSubmitting = false;
  // ValueNotifier: toggling the eye icon never calls setState on the parent screen.
  final _obscurePassword = ValueNotifier<bool>(true);

  // OTP State (Mobile)
  int _secondsRemaining = 30;
  Timer? _timer;
  bool _canResend = false;
  bool _isVerifying = false;
  bool _isOtpDispatchPending = false;

  // OTP State (Email)
  final TextEditingController _emailPinController = TextEditingController();
  int _emailSecondsRemaining = 30;
  Timer? _emailTimer;
  bool _canResendEmail = false;
  bool _isEmailVerifying = false;
  bool _isEmailVerified = false;
  // Registration-status lookups are opportunistic: a slow lookup must never delay OTP dispatch.
  // A definite rejection is still enforced before the account is created.
  EmailCheckResult? _emailStatus;
  static const Duration _statusCheckGrace = Duration(milliseconds: 350);

  // Errors
  String? _mobileError;
  String? _emailError;
  String? _passwordError;

  // Theme Colors (Aligned with Login/Forgot Password)
  static const Color _primary = Color(0xFF00B074);
  static const Color _onPrimary = Color(0xFFFFFFFF);
  static const Color _primaryContainer = Color(0xFFE6F8F2);
  static const Color _secondary = Color(0xFF0B2545);
  static const Color _background = Color(0xFFF8FAFC);
  static const Color _surface = Color(0xFFFFFFFF);
  static const Color _onSurface = Color(0xFF0B2545);
  static const Color _onSurfaceVariant = Color(0xFF475569);
  static const Color _outline = Color(0xFFCBD5E1);
  static const Color _error = Color(0xFFBA1A1A);

  // Pre-allocated TextStyles — never re-created during build()
  static final _tsBody15 = AppFont.style(
      fontSize: 15, fontWeight: FontWeight.w500, color: _onSurface);
  static final _tsHint15 = AppFont.style(
      fontSize: 15, fontWeight: FontWeight.w400,
      color: _onSurfaceVariant.withValues(alpha: 0.6));
  static final _tsTitle24 = AppFont.style(
      fontSize: 24, fontWeight: FontWeight.w700, color: _secondary, letterSpacing: -0.5);
  static final _tsSub14 = AppFont.style(
      fontSize: 14, color: _onSurfaceVariant, height: 1.4);
  static final _tsBtn16 = AppFont.style(
      fontSize: 16, fontWeight: FontWeight.w700, color: _onPrimary, letterSpacing: 0.2);
  static final _tsError12 = AppFont.style(
      fontSize: 12, fontWeight: FontWeight.w500, color: _error);
  static final _tsLink13 = AppFont.style(
      fontSize: 13, color: _onSurfaceVariant);
  static final _tsLinkBold13 = AppFont.style(
      fontSize: 13, fontWeight: FontWeight.w700, color: _primary);
  static final _tsPrefixBody = AppFont.style(
      fontSize: 15, fontWeight: FontWeight.w600, color: _onSurface);
  static final _tsOtpPin = AppFont.style(
      fontSize: 22, fontWeight: FontWeight.w700, color: _secondary);
  static final _tsOtpResendBold = AppFont.style(
      fontSize: 13, fontWeight: FontWeight.w700, color: _primary);
  static final _tsOtpCountdown = AppFont.style(
      fontSize: 13, fontWeight: FontWeight.w600, color: _primary);
  static final _tsOtpMuted = AppFont.style(
      fontSize: 13, fontWeight: FontWeight.w600, color: _onSurfaceVariant);

  @override
  void initState() {
    super.initState();
    // Only clear errors on typing — no full rebuild needed.
    _emailController.addListener(_clearEmailError);
    _resumeIfSignedIn();
  }

  void _clearEmailError() {
    if (_emailError != null || _emailStatus != null) {
      setState(() {
        _emailError = null;
        _emailStatus = null; // Never carry a status verdict across a changed email address.
      });
    }
  }

  void _resumeIfSignedIn() {
    final authVm = context.read<AuthViewModel>();
    final user = authVm.currentUser;
    if (!authVm.isAuthenticated || user == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.go('/portal/dashboard');
    });
  }

  bool _isHardEmailRejection(EmailCheckResult? result) {
    if (result == null) return false;
    return result.isRegistered ||
        result.isDisposable ||
        result.isRole ||
        result.status == 'undeliverable';
  }

  // Regex checks are now only computed inside PasswordCriteriaBox (its own widget).
  // The parent state only needs _isPasswordValid for the submit guard.
  bool _isPasswordCurrentlyValid() {
    final t = _passwordController.text;
    return t.length >= 8 &&
        t.contains(RegExp(r'[A-Z]')) &&
        t.contains(RegExp(r'[a-z]')) &&
        t.contains(RegExp(r'[0-9]')) &&
        t.contains(RegExp(r'[!@#\$%^&*(),.?":{}|<>_+\-=\[\]\\]'));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _emailTimer?.cancel();
    _emailController.removeListener(_clearEmailError);
    _mobileController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _pinController.dispose();
    _firstNameController.dispose();
    _lastNameController.dispose();
    _nameController.dispose();
    _dobController.dispose();
    _addressController.dispose();
    _cityController.dispose();
    _pincodeController.dispose();
    _emailPinController.dispose();
    _obscurePassword.dispose();
    _mobileFocusNode.dispose();
    _emailFocusNode.dispose();
    _passwordFocusNode.dispose();
    super.dispose();
  }

  // ==========================================
  // LOGIC: STEP 1 (Mobile Number)
  // ==========================================
  void _submitStepOne() async {
    final mobile = _mobileController.text.trim();

    String? mobileErr;

    if (mobile.isEmpty) {
      mobileErr = 'Required';
    } else if (mobile.length != 10 || !RegExp(r'^[6-9][0-9]{9}$').hasMatch(mobile)) {
      mobileErr = 'Invalid 10-digit number';
    }

    setState(() {
      _mobileError = mobileErr;
    });

    if (mobileErr != null) return;

    // OPTIMISTIC TRANSITION: Instantly advance to Step 1 without network delay!
    // Perceived user latency is 0ms.
    setState(() {
      _isSubmitting = false;
      _isOtpDispatchPending = true;
      _pinController.clear();
      _secondsRemaining = 30;
      _canResend = false;
      _currentStep = 1;
    });

    final authVm = context.read<AuthViewModel>();

    // Give the duplicate-number lookup a brief chance to answer. If it is slow, dispatch the OTP
    // anyway: the backend rejects an already-registered number at final sign-up, and the OTP verify
    // step also checks for an existing profile. This keeps a dead/slow status host off the critical path.
    final statusFuture = authVm.isMobileRegistered(mobile);
    final quickStatus = await statusFuture.timeout(
      _statusCheckGrace,
      onTimeout: () => null,
    );
    if (quickStatus == true) {
      if (!mounted || _currentStep != 1) return;
      // ROLLBACK: Pop back to step 0, refocus input and show error.
      setState(() {
        _isOtpDispatchPending = false;
        _currentStep = 0;
        _mobileError = 'Already registered. Please sign in.';
      });
      _mobileFocusNode.requestFocus();
      AppToast.error(context, 'This mobile number is already registered. Please sign in.');
      return;
    }

    final success = await authVm.sendOtp(mobile, purpose: OtpPurpose.register);
    if (!mounted || _currentStep != 1) return;

    if (success) {
      setState(() {
        _isOtpDispatchPending = false;
      });
      _startTimer(30);
    } else {
      // ROLLBACK: Pop back to step 0 on failure.
      setState(() {
        _isOtpDispatchPending = false;
        _currentStep = 0;
        _mobileError = authVm.errorMessage ?? 'Failed to send OTP';
      });
      _mobileFocusNode.requestFocus();
      AppToast.error(context, authVm.errorMessage ?? 'Failed to send OTP');
    }
  }

  // ==========================================
  // LOGIC: STEP 2 (OTP)
  // ==========================================
  void _startTimer([int seconds = 30]) {
    setState(() {
      _secondsRemaining = seconds;
      _canResend = false;
    });
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_secondsRemaining > 0) {
        setState(() => _secondsRemaining--);
      } else {
        setState(() => _canResend = true);
        _timer?.cancel();
      }
    });
  }

  void _startEmailTimer([int seconds = 30]) {
    setState(() {
      _emailSecondsRemaining = seconds;
      _canResendEmail = false;
    });
    _emailTimer?.cancel();
    _emailTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_emailSecondsRemaining > 0) {
        setState(() => _emailSecondsRemaining--);
      } else {
        setState(() => _canResendEmail = true);
        timer.cancel();
      }
    });
  }

  void _resendOtp() async {
    if (!_canResend || _isOtpDispatchPending) return;
    final mobile = _mobileController.text.trim();
    final authVm = context.read<AuthViewModel>();
    setState(() => _isOtpDispatchPending = true);
    final success = await authVm.sendOtp(mobile, purpose: OtpPurpose.register);
    if (!mounted) return;
    setState(() => _isOtpDispatchPending = false);
    if (success) {
      _startTimer(30);
      AppToast.success(context, 'Verification code resent successfully');
    } else {
      AppToast.error(context, authVm.errorMessage ?? 'Failed to resend OTP');
    }
  }

  void _verifyOtp() async {
    final pin = _pinController.text.trim();
    if (pin.length < 6) {
      AppToast.error(context, 'Please enter the complete 6-digit OTP');
      return;
    }

    setState(() => _isVerifying = true);
    final mobile = _mobileController.text.trim();
    final authVm = context.read<AuthViewModel>();
    final success = await authVm.verifyRegistrationOtp(mobile, pin);

    if (!mounted) return;
    setState(() => _isVerifying = false);

    if (success) {
      // The verified number may already be a customer (not caught earlier if it was never indexed).
      if (await authVm.signOutIfRegistered()) {
        if (!mounted) return;
        _pinController.clear();
        setState(() {
          _mobileError = 'Already registered. Please sign in.';
          _currentStep = 0;
        });
        AppToast.error(context, 'This mobile number is already registered. Please sign in.');
        return;
      }
      if (!mounted) return;
      setState(() => _currentStep = 2);
    } else {
      AppToast.error(context, authVm.errorMessage ?? 'Invalid OTP.');
    }
  }

  // ==========================================
  // LOGIC: STEP 2 (Gmail Validation & Send OTP)
  // ==========================================
  void _submitStepTwoEmail() async {
    final email = _emailController.text.trim();
    if (email.isEmpty) {
      setState(() => _emailError = 'Please enter your Gmail address');
      return;
    }
    if (!RegExp(r'^[\w\.\-]+@[a-zA-Z0-9\-]+(\.[a-zA-Z0-9\-]+)+$').hasMatch(email)) {
      setState(() => _emailError = 'Your email is incorrect. Enter the correct email.');
      return;
    }

    setState(() {
      _emailError = null;
      _isSubmitting = true;
    });

    final authVm = context.read<AuthViewModel>();

    // Same rule as mobile: a short grace for an obvious duplicate/disposable address, but never
    // block OTP dispatch on a slow email-validator response.
    final nullableStatusFuture = authVm.checkEmailStatus(email).then<EmailCheckResult?>((r) => r);
    final quickResult = await nullableStatusFuture.timeout(
      _statusCheckGrace,
      onTimeout: () => null,
    );
    _emailStatus = quickResult;
    // A late result still counts at final account creation, but only for the address it checked.
    nullableStatusFuture.then((late) {
      if (email == _emailController.text.trim()) _emailStatus = late;
    });

    if (_isHardEmailRejection(quickResult)) {
      if (!mounted) return;
      final result = quickResult!;
      setState(() {
        _isSubmitting = false;
        _emailError = result.isRegistered
            ? 'This email is already registered. Please sign in.'
            : (result.message ?? 'Your email is incorrect. Enter the correct email.');
      });
      return;
    }

    // Send OTP via MSG91 without waiting for a slow validator call.
    final sent = await authVm.sendEmailOtp(email);
    if (!mounted) return;
    setState(() => _isSubmitting = false);

    if (sent) {
      _emailPinController.clear();
      _startEmailTimer();
      setState(() => _currentStep = 3);
    } else {
      final msg = authVm.errorMessage ?? 'Your email is incorrect. Enter the correct email.';
      setState(() => _emailError = msg);
    }
  }

  // ==========================================
  // LOGIC: STEP 3 (Verify Email OTP & Resend via Gmail)
  // ==========================================
  void _resendEmailOtp() async {
    if (!_canResendEmail) return;
    final authVm = context.read<AuthViewModel>();
    final success = await authVm.resendEmailOtp();
    if (!mounted) return;
    if (success) {
      _startEmailTimer();
    } else {
      AppToast.error(context, authVm.errorMessage ?? 'Failed to resend OTP via Gmail');
    }
  }

  void _verifyEmailOtp() async {
    final pin = _emailPinController.text.trim();
    if (pin.length < 6) {
      AppToast.error(context, 'Please enter the complete 6-digit OTP');
      return;
    }

    setState(() => _isEmailVerifying = true);
    final email = _emailController.text.trim();
    final authVm = context.read<AuthViewModel>();
    final success = await authVm.verifyEmailOtp(email, pin);

    if (!mounted) return;
    setState(() => _isEmailVerifying = false);

    if (success) {
      _isEmailVerified = true;
      _emailTimer?.cancel();
      setState(() => _currentStep = 4);
    } else {
      AppToast.error(context, authVm.errorMessage ?? 'Invalid OTP.');
    }
  }

  // ==========================================
  // LOGIC: STEP 4 (Password Creation & Account Registration)
  // ==========================================
  // Step 4: name + date of birth, asked before the password.
  void _submitDetails() {
    if (!_detailsFormKey.currentState!.validate()) return;
    setState(() => _currentStep = 5);
  }

  // Step 5: gender + address.
  void _submitAddress() {
    if (!_addressFormKey.currentState!.validate()) return;
    setState(() => _currentStep = 6);
  }

  // Step 6: password. Then the biometric step if this device can do it, otherwise create the account now.
  void _submitStepFourPassword() {
    final password = _passwordController.text;
    String? passwordErr;
    if (password.isEmpty) {
      passwordErr = 'Required';
    } else if (!_isPasswordCurrentlyValid()) {
      passwordErr = 'Criteria not met';
    }
    setState(() => _passwordError = passwordErr);
    if (passwordErr != null) return;

    if (!_isEmailVerified) {
      setState(() => _currentStep = 2);
      return;
    }
    if (context.read<BiometricSecurityViewModel>().canOfferBiometric) {
      setState(() => _currentStep = 7);
    } else {
      _createAccount(enableBiometric: false);
    }
  }

  // Step 7: biometric choice. Enabling asks the device to confirm first.
  Future<void> _chooseBiometric(bool enable) async {
    if (_isSubmitting) return;
    final bioVm = context.read<BiometricSecurityViewModel>();
    if (enable) {
      setState(() => _isSubmitting = true);
      final ok = await bioVm.authenticateBiometric(
        reason: 'Confirm your ${bioVm.biometricTypeLabel} to enable SpeedMoney Screen Lock',
      );
      if (!mounted) return;
      if (!ok) {
        setState(() => _isSubmitting = false);
        AppToast.error(context, '${bioVm.biometricTypeLabel} was not confirmed. Please try again.');
        return;
      }
    }
    await _createAccount(enableBiometric: enable);
  }

  Future<void> _createAccount({bool enableBiometric = false}) async {
    final password = _passwordController.text;
    setState(() => _isSubmitting = true);
    final mobile = _mobileController.text.trim();
    final email = _emailController.text.trim();
    final authVm = context.read<AuthViewModel>();
    final bioVm = context.read<BiometricSecurityViewModel>();

    // The email-status lookup may have finished after OTP dispatch. Enforce a definite rejection
    // here as well as at the backend, so a slow validator cannot be bypassed by waiting longer.
    final emailCheck = _emailStatus;
    if (_isHardEmailRejection(emailCheck)) {
      setState(() {
        _isSubmitting = false;
        _currentStep = 2;
        _emailError = emailCheck!.isRegistered
            ? 'This email is already registered. Please sign in.'
            : (emailCheck.message ?? 'Your email is incorrect. Enter the correct email.');
      });
      return;
    }

    try {
      final success = await authVm.register(
        fullName: _nameController.text.trim(),
        firstName: _firstNameController.text.trim(),
        lastName: _lastNameController.text.trim(),
        mobileNumber: mobile,
        email: email,
        password: password,
        dob: _dobController.text.trim(),
      );
      if (success) {
        // Gender and address go on the new profile so the user proceeds directly to the dashboard.
        await authVm.completeOnboarding(
          fullName: _nameController.text.trim(),
          firstName: _firstNameController.text.trim(),
          lastName: _lastNameController.text.trim(),
          kyc: KycProfileEntity(
            dob: _dobController.text.trim(),
            gender: _gender,
            addressLine: _addressController.text.trim(),
            city: _cityController.text.trim(),
            state: _state,
            pincode: _pincodeController.text.trim(),
          ),
        );

        if (enableBiometric) {
          await bioVm.setBiometricEnabled(
            enable: true,
            userEmail: email,
            skipVerification: true,
          );
        } else {
          await bioVm.markSetupDone();
        }
      }
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      if (success) {
        context.go('/portal/dashboard');
        AppToast.success(context, 'Account created successfully! Welcome to SpeedMoney.');
      } else {
        final err = authVm.errorMessage ?? 'Failed to register.';
        if (err.toLowerCase().contains('expired') || err.toLowerCase().contains('new code')) {
          AppToast.error(context, 'Verification session expired. Please verify the code sent to your phone.');
          _resendOtp();
          setState(() => _currentStep = 1);
        } else {
          AppToast.error(context, err);
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSubmitting = false);
      AppToast.error(context, 'Registration error: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDesktop = MediaQuery.of(context).size.width >= 600;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_currentStep == 7) {
          if (!_isSubmitting) setState(() => _currentStep = 6);
        } else if (_currentStep == 6) {
          setState(() => _currentStep = 5);
        } else if (_currentStep == 5) {
          setState(() => _currentStep = 4);
        } else if (_currentStep == 4) {
          setState(() => _currentStep = 3);
        } else if (_currentStep == 3) {
          _emailTimer?.cancel();
          setState(() => _currentStep = 2);
        } else if (_currentStep == 2) {
          setState(() => _currentStep = 0);
        } else if (_currentStep == 1) {
          setState(() {
            _isOtpDispatchPending = false;
            _currentStep = 0;
          });
          _mobileFocusNode.requestFocus();
        } else if (_currentStep == 0) {
          // At initial step: navigate back to login instead of quitting the entire app
          final authVm = context.read<AuthViewModel>();
          if (authVm.isAuthenticated || FirebaseAuth.instance.currentUser != null) {
            authVm.logout();
          }
          if (context.canPop()) {
            context.pop();
          } else {
            context.go('/auth/login');
          }
        }
      },
      child: Scaffold(
        backgroundColor: isDesktop ? _primaryContainer : _background,
        resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: EdgeInsets.symmetric(
                horizontal: isDesktop ? 20 : 24, vertical: isDesktop ? 24 : 16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Container(
                padding: EdgeInsets.symmetric(
                    horizontal: isDesktop ? 28 : 8, vertical: isDesktop ? 28 : 12),
                decoration: isDesktop
                    ? BoxDecoration(
                        color: _surface,
                        borderRadius: BorderRadius.circular(32),
                        border: Border.all(color: _outline.withValues(alpha: 0.4)),
                        boxShadow: [
                          BoxShadow(
                            color: _secondary.withValues(alpha: 0.06),
                            blurRadius: 32,
                            offset: const Offset(0, 12),
                          ),
                        ],
                      )
                    : null,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Adjusted top spacing since progress bar is removed
                    const SizedBox(height: 24),

                    // Static header wrapped in RepaintBoundary — illustration,
                    // title and subtitle never repaint on form input changes.
                    RepaintBoundary(
                      child: Column(
                        children: [
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 350),
                            transitionBuilder: (child, animation) {
                              final curved = CurvedAnimation(
                                parent: animation,
                                curve: Curves.easeOutCubic,
                              );
                              return FadeTransition(
                                opacity: curved,
                                child: ScaleTransition(
                                  scale: Tween<double>(begin: 0.95, end: 1.0).animate(curved),
                                  child: child,
                                ),
                              );
                            },
                            child: SizedBox(
                              key: ValueKey(_currentStep),
                              height: 130,
                              child: Image.asset(
                                _getStepIllustration(),
                                fit: BoxFit.contain,
                                errorBuilder: (_, __, ___) => Icon(
                                  LucideIcons.imageOff, size: 48, color: _outline),
                              ),
                            ),
                          ),
                          const SizedBox(height: 24),
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 250),
                            child: Text(
                              _buildStepTitle(),
                              key: ValueKey('title_$_currentStep'),
                              style: _tsTitle24,
                            ),
                          ),
                          const SizedBox(height: 8),
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 250),
                            child: Padding(
                              key: ValueKey('sub_$_currentStep'),
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              child: Text(
                                _buildStepSubtitle(),
                                textAlign: TextAlign.center,
                                style: _tsSub14,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 32),

                    // Multi-Step Switcher (Slide + Fade)
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 350),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (Widget child, Animation<double> animation) {
                        final offsetAnimation = Tween<Offset>(
                          begin: const Offset(0.05, 0),
                          end: Offset.zero,
                        ).animate(animation);
                        return FadeTransition(
                          opacity: animation,
                          child: SlideTransition(
                            position: offsetAnimation,
                            child: child,
                          ),
                        );
                      },
                      child: _buildCurrentStep(),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

  // ==========================================
  // DYNAMIC TEXT & ILLUSTRATION HELPERS
  // ==========================================

  String _getStepIllustration() {
    switch (_currentStep) {
      case 0: return 'assets/images/illustrations/register_mobile.png';
      case 1: return 'assets/images/illustrations/register_otp.png';
      case 2: return 'assets/images/illustrations/register_identity.png';
      case 3: return 'assets/images/illustrations/register_otp.png';
      case 4: return 'assets/images/illustrations/register_identity.png';
      case 5: return 'assets/images/illustrations/register_identity.png';
      case 6: return 'assets/images/illustrations/register_security.png';
      case 7: return 'assets/images/illustrations/register_biometric.png';
      default: return 'assets/images/illustrations/register_mobile.png';
    }
  }
  String _buildStepTitle() {
    switch (_currentStep) {
      case 0: return 'Create Account';
      case 1: return 'Verify Phone';
      case 2: return 'Enter Gmail Address';
      case 3: return 'Verify Gmail Address';
      case 4: return 'Your Details';
      case 5: return 'Gender & Address';
      case 6: return 'Create Password';
      case 7: return 'Secure Your Account';
      default: return 'Register';
    }
  }
  String _buildStepSubtitle() {
    switch (_currentStep) {
      case 0: return 'Enter your mobile number to get started';
      case 1:
        return _isOtpDispatchPending
            ? 'Sending verification code to +91 ${_mobileController.text.trim()}...'
            : 'Enter the 6-digit code sent to +91 ${_mobileController.text.trim()}';
      case 2: return 'Enter your Gmail address to verify your account';
      case 3: return 'Enter the 6-digit code sent to ${_emailController.text.trim()}';
      case 4: return 'Enter your name and date of birth';
      case 5: return 'Add your gender and current address';
      case 6: return 'Set a strong password to protect your account';
      case 7:
        return 'Protect SpeedMoney with ${context.read<BiometricSecurityViewModel>().biometricTypeLabel} so only you can open it';
      default: return '';
    }
  }
  Widget _buildCurrentStep() {
    switch (_currentStep) {
      case 0: return _buildStepOne();
      case 1: return _buildStepTwo();
      case 2: return _buildStepTwoEmail();
      case 3: return _buildStepThreeEmailOtp();
      case 4: return _buildStepDetails();
      case 5: return _buildStepAddress();
      case 6: return _buildStepFourPassword();
      case 7: return _buildStepBiometric();
      default: return const SizedBox();
    }
  }
  // UI: STEP 1 (Mobile Number)
  // ==========================================
  Widget _buildStepOne() {
    return Column(
      key: const ValueKey(0),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildPillField(
          controller: _mobileController,
          focusNode: _mobileFocusNode,
          icon: LucideIcons.phone,
          hint: '10-digit mobile number',
          errorText: _mobileError,
          keyboardType: TextInputType.phone,
          maxLength: 10,
          prefixText: '+91 ',
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submitStepOne(),
        ),
        const SizedBox(height: 32),
        _buildPrimaryButton('Send OTP', _isSubmitting ? null : _submitStepOne),
        const SizedBox(height: 24),
        _buildLoginFooter(),
      ],
    );
  }

  // ==========================================
  // UI: STEP 2 (OTP Verification)
  // ==========================================
  Widget _buildStepTwo() {
    final defaultPinTheme = PinTheme(
      width: 48,
      height: 56,
      textStyle: _tsOtpPin,
      decoration: BoxDecoration(
          color: _surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _outline, width: 1)),
    );
    final focusedPinTheme = defaultPinTheme.copyWith(
        decoration: BoxDecoration(
            color: _surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _primary, width: 1.5)));
    final submittedPinTheme = defaultPinTheme.copyWith(
        decoration: BoxDecoration(
            color: _primary.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _primary, width: 1)));

    return Column(
      key: const ValueKey(1),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Opacity(
          opacity: _isOtpDispatchPending ? 0.45 : 1.0,
          child: IgnorePointer(
            ignoring: _isOtpDispatchPending,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Pinput(
                length: 6,
                enabled: !_isOtpDispatchPending,
                controller: _pinController,
                defaultPinTheme: defaultPinTheme,
                focusedPinTheme: focusedPinTheme,
                submittedPinTheme: submittedPinTheme,
                pinputAutovalidateMode: PinputAutovalidateMode.onSubmit,
                showCursor: true,
                autofocus: true,
                onCompleted: (_) => _verifyOtp(),
              ),
            ),
          ),
        ),

        if (_isOtpDispatchPending) ...[
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2, color: _primary),
              ),
              const SizedBox(width: 8),
              Text(
                'Sending verification code...',
                style: _tsSub14.copyWith(fontSize: 13, color: _primary, fontWeight: FontWeight.w500),
              ),
            ],
          ),
        ],

        const SizedBox(height: 32),
        _buildPrimaryButton(
          'Verify & Proceed',
          (_isVerifying || _isOtpDispatchPending) ? null : _verifyOtp,
        ),
        const SizedBox(height: 24),

        if (!_isOtpDispatchPending)
          Center(
            child: Wrap(
              alignment: WrapAlignment.center,
              children: [
                Text("Didn't receive code? ", style: _tsLink13),
                if (!_canResend)
                  Text('Resend in ${_secondsRemaining}s', style: _tsOtpCountdown)
                else
                  InkWell(
                    onTap: _resendOtp,
                    borderRadius: BorderRadius.circular(4),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                      child: Text('Resend OTP', style: _tsOtpResendBold),
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 24),

        Center(
          child: TextButton(
            onPressed: () {
              setState(() {
                _isOtpDispatchPending = false;
                _currentStep = 0;
              });
              _mobileFocusNode.requestFocus();
            },
            child: Text('Change Number', style: _tsOtpMuted),
          ),
        ),
      ],
    );
  }

  // ==========================================
  // ==========================================
  // UI: STEP 2 (Enter Gmail Address)
  // ==========================================
  Widget _buildStepTwoEmail() {
    return Column(
      key: const ValueKey(2),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildPillField(
          controller: _emailController,
          focusNode: _emailFocusNode,
          icon: LucideIcons.mail,
          hint: 'Enter your Gmail address',
          errorText: _emailError,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submitStepTwoEmail(),
        ),
        const SizedBox(height: 32),
        _buildPrimaryButton(
          _isSubmitting ? 'Verifying & Sending...' : 'Send Verification Code',
          _isSubmitting ? null : _submitStepTwoEmail,
        ),
        const SizedBox(height: 24),
        Center(
          child: TextButton(
            onPressed: _isSubmitting ? null : () => setState(() => _currentStep = 0),
            child: Text('Change Phone Number', style: _tsOtpMuted),
          ),
        ),
      ],
    );
  }

  // ==========================================
  // UI: STEP 3 (Verify Gmail OTP)
  // ==========================================
  Widget _buildStepThreeEmailOtp() {
    final defaultPinTheme = PinTheme(
      width: 48,
      height: 52,
      textStyle: _tsOtpPin,
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _outline),
      ),
    );

    final focusedPinTheme = defaultPinTheme.copyWith(
      decoration: defaultPinTheme.decoration!.copyWith(
        border: Border.all(color: _primary, width: 2),
      ),
    );

    final errorPinTheme = defaultPinTheme.copyWith(
      decoration: defaultPinTheme.decoration!.copyWith(
        border: Border.all(color: _error, width: 1.5),
      ),
    );

    return Column(
      key: const ValueKey(3),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Pinput(
            length: 6,
            controller: _emailPinController,
            defaultPinTheme: defaultPinTheme,
            focusedPinTheme: focusedPinTheme,
            errorPinTheme: errorPinTheme,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onCompleted: (_) => _verifyEmailOtp(),
          ),
        ),
        const SizedBox(height: 32),
        _buildPrimaryButton(
          _isEmailVerifying ? 'Verifying...' : 'Verify Code',
          _isEmailVerifying ? null : _verifyEmailOtp,
        ),
        const SizedBox(height: 24),
        Center(
          child: Wrap(
            alignment: WrapAlignment.center,
            children: [
              Text("Didn't receive code? ", style: _tsLink13),
              if (!_canResendEmail)
                Text('Resend in ${_emailSecondsRemaining}s', style: _tsOtpCountdown)
              else
                InkWell(
                  onTap: _resendEmailOtp,
                  borderRadius: BorderRadius.circular(4),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                    child: Text('Resend OTP', style: _tsOtpResendBold),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        Center(
          child: TextButton(
            onPressed: () {
              _emailTimer?.cancel();
              setState(() => _currentStep = 2);
            },
            child: Text('Change Email Address', style: _tsOtpMuted),
          ),
        ),
      ],
    );
  }

  // ==========================================
  // UI: STEP 4 (Create Password & Submit)
  // ==========================================
  Widget _buildStepDetails() {
    return Section1BioData(
      key: const ValueKey(4),
      formKey: _detailsFormKey,
      fullNameController: _nameController,
      firstNameController: _firstNameController,
      lastNameController: _lastNameController,
      dobController: _dobController,
      onSubmit: _submitDetails,
    );
  }

  // ==========================================
  // UI: STEP 6 (Biometric choice, last step before the account is created)
  // ==========================================
  Widget _buildStepBiometric() {
    final label = context.read<BiometricSecurityViewModel>().biometricTypeLabel;

    return Column(
      key: const ValueKey(7),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        _buildPrimaryButton('Enable $label', _isSubmitting ? null : () => _chooseBiometric(true)),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 50,
                child: OutlinedButton(
                  onPressed: _isSubmitting ? null : () => setState(() => _currentStep = 6),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _onSurfaceVariant,
                    side: const BorderSide(color: _outline, width: 1.2),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                    textStyle: AppFont.style(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  child: const Text('Back'),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: SizedBox(
                height: 50,
                child: OutlinedButton(
                  onPressed: _isSubmitting ? null : () => _chooseBiometric(false),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _onSurfaceVariant,
                    side: const BorderSide(color: _outline, width: 1.2),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                    textStyle: AppFont.style(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  child: const Text('Skip for now'),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildStepAddress() {
    return Section2GenderAddress(
      key: const ValueKey(5),
      formKey: _addressFormKey,
      addressController: _addressController,
      cityController: _cityController,
      pincodeController: _pincodeController,
      gender: _gender,
      state: _state,
      onGenderChanged: (v) => setState(() => _gender = v),
      onStateChanged: (v) => setState(() => _state = v),
      isSubmitting: false,
      showBack: true,
      onBack: () => setState(() => _currentStep = 4),
      onSubmit: _submitAddress,
    );
  }

  Widget _buildStepFourPassword() {
    return Column(
      key: const ValueKey(6),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildPillField(
          controller: _passwordController,
          focusNode: _passwordFocusNode,
          icon: LucideIcons.lock,
          hint: 'Create password',
          errorText: _passwordError,
          obscureNotifier: _obscurePassword,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _isSubmitting ? null : _submitStepFourPassword(),
        ),
        PasswordCriteriaBox(controller: _passwordController),
        const SizedBox(height: 32),
        _buildPrimaryButton(
          context.read<BiometricSecurityViewModel>().canOfferBiometric ? 'Continue' : 'Create Account',
          _isSubmitting ? null : _submitStepFourPassword,
        ),
        const SizedBox(height: 24),
        Center(
          child: TextButton(
            onPressed: () => setState(() => _currentStep = 5),
            child: Text('Edit My Details', style: _tsOtpMuted),
          ),
        ),
      ],
    );
  }

  // ==========================================
  // REUSABLE UI WIDGETS
  // ==========================================

  Widget _buildPillField({
    required TextEditingController controller,
    required FocusNode focusNode,
    required IconData icon,
    required String hint,
    String? errorText,
    // Use obscureNotifier for password fields instead of bool obscureText.
    // This avoids calling setState on the parent when toggling visibility.
    ValueNotifier<bool>? obscureNotifier,
    TextInputType? keyboardType,
    TextInputAction? textInputAction,
    TextCapitalization textCapitalization = TextCapitalization.none,
    List<TextInputFormatter>? inputFormatters,
    int? maxLength,
    Widget? suffixIcon,
    bool readOnly = false,
    VoidCallback? onTap,
    ValueChanged<String>? onSubmitted,
    String? prefixText,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListenableBuilder(
          listenable: Listenable.merge([
            focusNode,
            if (obscureNotifier != null) obscureNotifier,
          ]),
          builder: (_, __) {
            final isObscure = obscureNotifier?.value ?? false;
            final hasFocus = focusNode.hasFocus;
            return TextFormField(
              controller: controller,
              focusNode: focusNode,
              obscureText: isObscure,
              keyboardType: keyboardType,
              textInputAction: textInputAction,
              textCapitalization: textCapitalization,
              inputFormatters: inputFormatters,
              maxLength: maxLength,
              readOnly: readOnly,
              onTap: onTap,
              onFieldSubmitted: onSubmitted,
              style: _tsBody15,
              decoration: InputDecoration(
                prefixIcon: prefixText != null
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(left: 18, right: 8),
                            child: Icon(
                              icon,
                              size: 20,
                              color: hasFocus ? _primary : _onSurfaceVariant,
                            ),
                          ),
                          Text(
                            prefixText,
                            style: _tsPrefixBody,
                          ),
                          const SizedBox(width: 2),
                        ],
                      )
                    : Icon(
                        icon,
                        size: 20,
                        color: hasFocus ? _primary : _onSurfaceVariant,
                      ),
                prefixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 24),
                suffixIcon: obscureNotifier != null
                    ? GestureDetector(
                        onTap: () => obscureNotifier.value = !obscureNotifier.value,
                        behavior: HitTestBehavior.opaque,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 16),
                          child: Icon(
                            isObscure ? LucideIcons.eyeOff : LucideIcons.eye,
                            size: 20, color: _onSurfaceVariant,
                          ),
                        ),
                      )
                    : suffixIcon != null
                        ? Padding(
                            padding: const EdgeInsets.only(right: 16),
                            child: suffixIcon,
                          )
                        : null,
                suffixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 24),
                filled: true,
                fillColor: _surface,
                hintText: hint,
                hintStyle: _tsHint15,
                contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
                counterText: '',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(30),
                  borderSide: BorderSide(color: _outline),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(30),
                  borderSide: BorderSide(
                    color: errorText != null ? _error : _outline),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(30),
                  borderSide: BorderSide(
                    color: errorText != null ? _error : _primary, width: 1.5),
                ),
                errorBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(30),
                  borderSide: const BorderSide(color: _error),
                ),
                focusedErrorBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(30),
                  borderSide: const BorderSide(color: _error, width: 1.5),
                ),
                errorStyle: const TextStyle(height: 0),
              ),
            );
          },
        ),
        if (errorText != null)
          Padding(
            padding: const EdgeInsets.only(left: 20, top: 8),
            child: Text(errorText, style: _tsError12),
          ),
      ],
    );
  }

  Widget _buildPrimaryButton(String text, VoidCallback? onPressed) {
    return SizedBox(
      width: double.infinity,
      height: 56,
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: _primary,
          foregroundColor: _onPrimary,
          elevation: 0,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        ),
        child: _isSubmitting || _isVerifying
            ? const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                    strokeWidth: 2.5, color: _onPrimary))
            : Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _tsBtn16,
              ),
      ),
    );
  }

  Widget _buildLoginFooter() {
    return Center(
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text("Already have an account? ", style: _tsLink13),
          InkWell(
            onTap: () async {
              final authVm = context.read<AuthViewModel>();
              if (authVm.isAuthenticated || FirebaseAuth.instance.currentUser != null) {
                await authVm.logout();
              }
              if (!mounted) return;
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/auth/login');
              }
            },
            borderRadius: BorderRadius.circular(4),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Text('Sign in', style: _tsLinkBold13),
            ),
          ),
        ],
      ),
    );
  }

}
