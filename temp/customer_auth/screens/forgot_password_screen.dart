import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:sm_customer/app/theme/app_text_theme.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pinput/pinput.dart';
import 'package:provider/provider.dart';
import 'package:sm_customer/core/utils/app_toast.dart';
import 'package:sm_customer/features/auth/presentation/viewmodels/auth_viewmodel.dart';

enum _ResetStep { enterMobile, verifyOtp, setNewPassword }

class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  _ResetStep _currentStep = _ResetStep.enterMobile;

  // Controllers
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _otpController = TextEditingController();
  final TextEditingController _newPasswordController = TextEditingController();
  final TextEditingController _confirmPasswordController = TextEditingController();

  // Focus Nodes
  final FocusNode _phoneFocusNode = FocusNode();
  final FocusNode _newPasswordFocusNode = FocusNode();
  final FocusNode _confirmPasswordFocusNode = FocusNode();

  // State
  int _secondsRemaining = 45;
  Timer? _timer;
  bool _canResend = false;
  bool _obscureNewPassword = true;
  bool _obscureConfirmPassword = true;
  bool _isSubmitting = false;

  // Errors
  String? _phoneError;
  String? _newPasswordError;
  String? _confirmPasswordError;

  // Theme Palette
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

  @override
  void initState() {
    super.initState();
    _phoneController.addListener(() {
      if (_phoneError != null) setState(() => _phoneError = null);
    });
    _newPasswordController.addListener(() {
      if (_newPasswordError != null) setState(() => _newPasswordError = null);
      if (mounted) setState(() {});
    });
    _confirmPasswordController.addListener(() {
      if (_confirmPasswordError != null) setState(() => _confirmPasswordError = null);
      if (mounted) setState(() {});
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final currentUser = context.read<AuthViewModel>().currentUser;
      if (currentUser != null && currentUser.mobileNumber.isNotEmpty) {
        final digits = currentUser.mobileNumber.replaceAll(RegExp(r'[^0-9]'), '');
        final last10 = digits.length >= 10 ? digits.substring(digits.length - 10) : digits;
        if (_phoneController.text.isEmpty && last10.length == 10) {
          _phoneController.text = last10;
        }
      }
    });
  }

  void _handleBackOrExit() {
    if (_currentStep == _ResetStep.verifyOtp) {
      setState(() => _currentStep = _ResetStep.enterMobile);
    } else if (_currentStep == _ResetStep.setNewPassword) {
      // Previous step is OTP verification: do not redirect, nothing should show
      return;
    } else {
      _exitToAppropriateScreen();
    }
  }

  void _exitToAppropriateScreen() {
    if (context.canPop()) {
      context.pop();
    } else {
      final authVm = context.read<AuthViewModel>();
      final targetRoute =
          authVm.currentUser != null ? '/portal/dashboard' : '/auth/login';
      context.go(targetRoute);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _phoneController.dispose();
    _otpController.dispose();
    _newPasswordController.dispose();
    _confirmPasswordController.dispose();
    _phoneFocusNode.dispose();
    _newPasswordFocusNode.dispose();
    _confirmPasswordFocusNode.dispose();
    super.dispose();
  }

  // Password rules validation
  bool get _hasMinLength => _newPasswordController.text.length >= 8;
  bool get _hasUppercase => _newPasswordController.text.contains(RegExp(r'[A-Z]'));
  bool get _hasLowercase => _newPasswordController.text.contains(RegExp(r'[a-z]'));
  bool get _hasDigit => _newPasswordController.text.contains(RegExp(r'[0-9]'));
  bool get _hasSpecialChar =>
      _newPasswordController.text.contains(RegExp(r'[!@#\$%^&*(),.?":{}|<>_+\-=\[\]\\]'));
  bool get _isPasswordValid =>
      _hasMinLength && _hasUppercase && _hasLowercase && _hasDigit && _hasSpecialChar;

  void _startResendTimer() {
    setState(() {
      _secondsRemaining = 45;
      _canResend = false;
    });
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_secondsRemaining > 0) {
        setState(() => _secondsRemaining--);
      } else {
        setState(() => _canResend = true);
        _timer?.cancel();
      }
    });
  }

  // â”€â”€â”€ Step 1: Send OTP â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  Future<void> _handleSendOtp() async {
    final phone = _phoneController.text.trim().replaceAll(RegExp(r'[^0-9]'), '');
    if (phone.isEmpty) {
      setState(() => _phoneError = 'Required');
      return;
    }

    if (phone.length != 10 || !RegExp(r'^[6-9][0-9]{9}$').hasMatch(phone)) {
      setState(() => _phoneError = 'Invalid 10-digit number');
      return;
    }

    setState(() => _isSubmitting = true);
    final authVm = context.read<AuthViewModel>();

    // Only a definite "not registered" stops the flow. Give the lookup a brief grace period, then
    // dispatch the OTP regardless of a slow status host; the reset proof still fails for an unknown
    // number, so no account action can happen without a real registration.
    final statusFuture = authVm.isMobileRegistered(phone);
    final quickRegistered = await statusFuture.timeout(
      const Duration(milliseconds: 350),
      onTimeout: () => null,
    );
    if (quickRegistered == false) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _phoneError = 'Mobile number is not registered';
      });
      AppToast.error(context, 'No account found with +91 $phone.');
      return;
    }

    final success = await authVm.sendResetPasswordOtp(phone);
    if (!mounted) return;
    setState(() => _isSubmitting = false);

    if (success) {
      _startResendTimer();
      setState(() => _currentStep = _ResetStep.verifyOtp);
      AppToast.success(context, 'Verification code sent to +91 $phone');
    } else {
      AppToast.error(
        context,
        authVm.errorMessage ?? 'Failed to send OTP. Please check your number.',
      );
    }
  }

  // â”€â”€â”€ Step 2: Verify OTP â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  Future<void> _handleVerifyOtp() async {
    final otp = _otpController.text.trim();
    if (otp.length < 6) {
      AppToast.error(context, 'Please enter the complete 6-digit code.');
      return;
    }

    setState(() => _isSubmitting = true);
    final phone = _phoneController.text.trim().replaceAll(RegExp(r'[^0-9]'), '');
    final authVm = context.read<AuthViewModel>();
    final success = await authVm.verifyResetPasswordOtp(phone, otp);

    if (!mounted) return;
    setState(() => _isSubmitting = false);

    if (success) {
      _timer?.cancel();
      // No sign-in here: the backend holds the verification and applies the new password itself.
      setState(() => _currentStep = _ResetStep.setNewPassword);
      AppToast.success(context, 'Mobile number verified successfully.');
    } else {
      AppToast.error(
        context,
        authVm.errorMessage ?? 'Invalid verification code. Please try again.',
      );
    }
  }

  // â”€â”€â”€ Step 3: Set New Password â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  Future<void> _handleUpdatePassword() async {
    final newPassword = _newPasswordController.text;
    final confirmPassword = _confirmPasswordController.text;

    String? pwdErr;
    String? confirmErr;

    if (newPassword.isEmpty) {
      pwdErr = 'Required';
    } else if (newPassword.length < 8) {
      pwdErr = 'Minimum 8 characters required';
    } else if (!_isPasswordValid) {
      pwdErr = 'Please meet all password requirements';
    }

    if (confirmPassword.isEmpty) {
      confirmErr = 'Required';
    } else if (newPassword != confirmPassword) {
      confirmErr = 'Passwords do not match';
    }

    setState(() {
      _newPasswordError = pwdErr;
      _confirmPasswordError = confirmErr;
    });

    if (pwdErr != null || confirmErr != null) return;

    setState(() => _isSubmitting = true);
    final phone = _phoneController.text.trim().replaceAll(RegExp(r'[^0-9]'), '');
    final authVm = context.read<AuthViewModel>();
    final success = await authVm.setNewPassword(
      newPassword,
      mobileNumber: phone,
    );

    if (!mounted) return;
    setState(() => _isSubmitting = false);

    if (success) {
      AppToast.success(context, 'Password updated successfully.');
      final targetRoute =
          authVm.currentUser != null ? '/portal/dashboard' : '/auth/login';
      context.go(targetRoute);
    } else {
      AppToast.error(
        context,
        authVm.errorMessage ?? 'Failed to update password. Please try again.',
      );
    }
  }

  // The OTP already proved the number, so skipping the new password signs the user straight in.
  Future<void> _handleSkipToSignIn() async {
    setState(() => _isSubmitting = true);
    final phone = _phoneController.text.trim().replaceAll(RegExp(r'[^0-9]'), '');
    final authVm = context.read<AuthViewModel>();
    final success = await authVm.signInAfterReset(phone);
    if (!mounted) return;
    setState(() => _isSubmitting = false);
    if (success) {
      context.go('/portal/dashboard');
    } else {
      AppToast.error(context, authVm.errorMessage ?? 'Could not sign you in. Please try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDesktop = MediaQuery.of(context).size.width >= 600;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleBackOrExit();
      },
      child: Scaffold(
        backgroundColor: isDesktop ? _primaryContainer : _background,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.symmetric(
                horizontal: isDesktop ? 20 : 24,
                vertical: isDesktop ? 28 : 16,
              ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: isDesktop ? 28 : 12,
                  vertical: isDesktop ? 28 : 16,
                ),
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
                    // Contextual Step Icon
                    Center(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 300),
                        transitionBuilder: (child, animation) {
                          return ScaleTransition(scale: animation, child: child);
                        },
                        child: Container(
                          key: ValueKey(_currentStep),
                          padding: const EdgeInsets.all(20),
                          decoration: BoxDecoration(
                            color: _primaryContainer,
                            shape: BoxShape.circle,
                            border: Border.all(color: _primary.withValues(alpha: 0.2), width: 2),
                          ),
                          child: Icon(
                            _currentStep == _ResetStep.enterMobile
                                ? LucideIcons.smartphone
                                : _currentStep == _ResetStep.verifyOtp
                                    ? LucideIcons.messageSquare
                                    : LucideIcons.keyRound,
                            size: 32,
                            color: _primary,
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 20),

                    // Step Title
                    Center(
                      child: Text(
                        _buildStepTitle(),
                        style: AppFont.style(
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                          color: _secondary,
                          letterSpacing: -0.5,
                        ),
                      ),
                    ),

                    const SizedBox(height: 8),

                    // Step Subtitle
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Text(
                          _buildStepSubtitle(),
                          textAlign: TextAlign.center,
                          style: AppFont.style(
                            fontSize: 14,
                            color: _onSurfaceVariant,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 32),

                    // Step Content Switcher (Added Slide + Fade Animation)
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 350),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, animation) {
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
                      child: _buildCurrentStepContent(),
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

  String _buildStepTitle() {
    switch (_currentStep) {
      case _ResetStep.enterMobile:
        return 'Forgot Password?';
      case _ResetStep.verifyOtp:
        return 'Verification';
      case _ResetStep.setNewPassword:
        return 'New Password';
    }
  }

  String _buildStepSubtitle() {
    switch (_currentStep) {
      case _ResetStep.enterMobile:
        return 'No worries. Enter your registered mobile number to reset your password.';
      case _ResetStep.verifyOtp:
        return 'Enter the 6-digit verification code sent to +91 ${_phoneController.text.trim()}';
      case _ResetStep.setNewPassword:
        return 'Create a strong new password to secure your account.';
    }
  }

  // â”€â”€â”€ Active Step Content â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  Widget _buildCurrentStepContent() {
    switch (_currentStep) {
      case _ResetStep.enterMobile:
        return _buildStep1Mobile();
      case _ResetStep.verifyOtp:
        return _buildStep2Otp();
      case _ResetStep.setNewPassword:
        return _buildStep3NewPassword();
    }
  }

  // â”€â”€â”€ UI: Step 1 (Mobile Input) â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  Widget _buildStep1Mobile() {
    return Column(
      key: const ValueKey('step_1_mobile'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildPillField(
          controller: _phoneController,
          focusNode: _phoneFocusNode,
          icon: LucideIcons.phone,
          hint: '10-digit mobile number',
          errorText: _phoneError,
          keyboardType: TextInputType.phone,
          maxLength: 10,
          prefixText: '+91 ',
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _handleSendOtp(),
        ),
        const SizedBox(height: 28),
        _buildPrimaryButton('Send OTP', _isSubmitting ? null : _handleSendOtp),
        const SizedBox(height: 24),
        _buildLoginFooter(),
      ],
    );
  }

  // â”€â”€â”€ UI: Step 2 (OTP Verification) â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  Widget _buildStep2Otp() {
    final defaultPinTheme = PinTheme(
      width: 48,
      height: 54,
      textStyle: AppFont.style(
        fontSize: 20,
        fontWeight: FontWeight.w700,
        color: _secondary,
      ),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _outline, width: 1),
      ),
    );

    final focusedPinTheme = defaultPinTheme.copyWith(
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _primary, width: 1.5),
      ),
    );

    final submittedPinTheme = defaultPinTheme.copyWith(
      decoration: BoxDecoration(
        color: _primary.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _primary, width: 1),
      ),
    );

    return Column(
      key: const ValueKey('step_2_otp'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [

        FittedBox(
          fit: BoxFit.scaleDown,
          child: Pinput(
            length: 6,
            controller: _otpController,
            defaultPinTheme: defaultPinTheme,
            focusedPinTheme: focusedPinTheme,
            submittedPinTheme: submittedPinTheme,
            autofocus: true,
            onCompleted: (_) => _handleVerifyOtp(),
          ),
        ),

        const SizedBox(height: 32),
        _buildPrimaryButton('Verify Code', _isSubmitting ? null : _handleVerifyOtp),
        const SizedBox(height: 24),

        Center(
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                "Didn't receive the code? ",
                style: AppFont.style(fontSize: 13, color: _onSurfaceVariant),
              ),
              if (!_canResend)
                Text(
                  'Resend in ${_secondsRemaining}s',
                  style: AppFont.style(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: _primary,
                  ),
                )
              else
                InkWell(
                  onTap: _handleSendOtp,
                  borderRadius: BorderRadius.circular(4),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                    child: Text(
                      'Resend OTP',
                      style: AppFont.style(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: _primary,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Center(
          child: TextButton(
            onPressed: () => setState(() => _currentStep = _ResetStep.enterMobile),
            child: Text(
              'Change mobile number',
              style: AppFont.style(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: _onSurfaceVariant,
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        _buildLoginFooter(),
      ],
    );
  }

  // â”€â”€â”€ UI: Step 3 (Set New Password) â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  Widget _buildStep3NewPassword() {
    return Column(
      key: const ValueKey('step_3_new_password'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildPillField(
          controller: _newPasswordController,
          focusNode: _newPasswordFocusNode,
          icon: LucideIcons.lock,
          hint: 'New password',
          errorText: _newPasswordError,
          obscureText: _obscureNewPassword,
          textInputAction: TextInputAction.next,
          onSubmitted: (_) => _confirmPasswordFocusNode.requestFocus(),
          suffixIcon: GestureDetector(
            onTap: () => setState(() => _obscureNewPassword = !_obscureNewPassword),
            behavior: HitTestBehavior.opaque,
            child: Icon(
              _obscureNewPassword ? LucideIcons.eyeOff : LucideIcons.eye,
              size: 20,
              color: _onSurfaceVariant,
            ),
          ),
        ),

        const SizedBox(height: 16),

        // Password criteria badges
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _buildRequirementBadge('8+ chars', _hasMinLength),
            _buildRequirementBadge('Uppercase', _hasUppercase),
            _buildRequirementBadge('Lowercase', _hasLowercase),
            _buildRequirementBadge('Number', _hasDigit),
            _buildRequirementBadge('Special char', _hasSpecialChar),
          ],
        ),

        const SizedBox(height: 20),

        _buildPillField(
          controller: _confirmPasswordController,
          focusNode: _confirmPasswordFocusNode,
          icon: LucideIcons.lock,
          hint: 'Confirm new password',
          errorText: _confirmPasswordError,
          obscureText: _obscureConfirmPassword,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _handleUpdatePassword(),
          suffixIcon: GestureDetector(
            onTap: () =>
                setState(() => _obscureConfirmPassword = !_obscureConfirmPassword),
            behavior: HitTestBehavior.opaque,
            child: Icon(
              _obscureConfirmPassword ? LucideIcons.eyeOff : LucideIcons.eye,
              size: 20,
              color: _onSurfaceVariant,
            ),
          ),
        ),

        const SizedBox(height: 32),
        _buildPrimaryButton('Update Password', _isSubmitting ? null : _handleUpdatePassword),
        const SizedBox(height: 12),
        SizedBox(
          height: 52,
          child: OutlinedButton.icon(
            onPressed: _isSubmitting ? null : _handleSkipToSignIn,
            icon: const Icon(LucideIcons.logIn, size: 18, color: _primary),
            label: Text(
              'Skip to Sign In',
              style: AppFont.style(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: _primary,
              ),
            ),
            style: OutlinedButton.styleFrom(
              side: BorderSide(color: _primary.withValues(alpha: 0.6), width: 1.5),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(28),
              ),
              backgroundColor: _primary.withValues(alpha: 0.04),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRequirementBadge(String label, bool isMet) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isMet ? _primary.withValues(alpha: 0.1) : _background,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isMet ? _primary.withValues(alpha: 0.3) : _outline,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isMet ? LucideIcons.checkCircle2 : LucideIcons.circle,
            size: 12,
            color: isMet ? _primary : _onSurfaceVariant.withValues(alpha: 0.5),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: AppFont.style(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: isMet ? _primary : _onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  // â”€â”€â”€ Helpers â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  Widget _buildPillField({
    required TextEditingController controller,
    required FocusNode focusNode,
    required IconData icon,
    required String hint,
    String? errorText,
    bool obscureText = false,
    Widget? suffixIcon,
    TextInputType keyboardType = TextInputType.text,
    TextInputAction? textInputAction,
    int? maxLength,
    List<TextInputFormatter>? inputFormatters,
    ValueChanged<String>? onSubmitted,
    String? prefixText,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: controller,
          focusNode: focusNode,
          obscureText: obscureText,
          keyboardType: keyboardType,
          textInputAction: textInputAction,
          maxLength: maxLength,
          inputFormatters: inputFormatters,
          onSubmitted: onSubmitted,
          style: AppFont.style(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: _onSurface,
          ),
          decoration: InputDecoration(
            filled: true,
            fillColor: _surface,
            hintText: hint,
            hintStyle: AppFont.style(
              fontSize: 15,
              fontWeight: FontWeight.w400,
              color: _onSurfaceVariant.withValues(alpha: 0.6),
            ),
            contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
            counterText: '',
            prefixIcon: ListenableBuilder(
              listenable: focusNode,
              builder: (context, _) => prefixText != null
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(left: 18, right: 8),
                          child: Icon(
                            icon,
                            size: 20,
                            color: focusNode.hasFocus ? _primary : _onSurfaceVariant,
                          ),
                        ),
                        Text(
                          prefixText,
                          style: AppFont.style(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: _onSurface,
                          ),
                        ),
                        const SizedBox(width: 2),
                      ],
                    )
                  : Padding(
                      padding: const EdgeInsets.only(left: 18, right: 12),
                      child: Icon(
                        icon,
                        size: 20,
                        color: focusNode.hasFocus ? _primary : _onSurfaceVariant,
                      ),
                    ),
            ),
            prefixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 24),
            suffixIcon: suffixIcon != null
                ? Padding(
                    padding: const EdgeInsets.only(right: 16),
                    child: suffixIcon,
                  )
                : null,
            suffixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 24),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(30),
              borderSide: const BorderSide(color: _outline, width: 1),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(30),
              borderSide: BorderSide(
                color: errorText != null ? _error : _outline,
                width: 1,
              ),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(30),
              borderSide: BorderSide(
                color: errorText != null ? _error : _primary,
                width: 1.5,
              ),
            ),
            errorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(30),
              borderSide: const BorderSide(color: _error, width: 1),
            ),
            focusedErrorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(30),
              borderSide: const BorderSide(color: _error, width: 1.5),
            ),
            errorStyle: const TextStyle(height: 0),
          ),
        ),
        if (errorText != null)
          Padding(
            padding: const EdgeInsets.only(left: 20, top: 8),
            child: Text(
              errorText,
              style: AppFont.style(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: _error,
              ),
            ),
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
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        ),
        child: _isSubmitting
            ? const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2.5, color: _onPrimary),
              )
            : Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppFont.style(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: _onPrimary,
                  letterSpacing: 0.2,
                ),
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
          Text(
            'Remember your password? ',
            style: AppFont.style(
              fontSize: 14, 
              color: _onSurfaceVariant,
            ),
          ),
          InkWell(
            onTap: _exitToAppropriateScreen,
            borderRadius: BorderRadius.circular(4),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Text(
                'Log in',
                style: AppFont.style(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: _primary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}