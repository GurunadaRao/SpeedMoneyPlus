import 'dart:async';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:sm_customer/app/theme/app_text_theme.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pinput/pinput.dart';
import 'package:provider/provider.dart';
import 'package:sm_customer/core/constants/app_constants.dart';
import 'package:sm_customer/app/theme/app_colors.dart';
import 'package:sm_customer/core/utils/app_toast.dart';
import 'package:sm_customer/shared/widgets/brand_logo.dart';
import 'package:sm_customer/features/auth/presentation/viewmodels/auth_viewmodel.dart';

class OtpVerifyScreen extends StatefulWidget {
  final String? phone;

  const OtpVerifyScreen({super.key, this.phone});

  @override
  State<OtpVerifyScreen> createState() => _OtpVerifyScreenState();
}

class _OtpVerifyScreenState extends State<OtpVerifyScreen> {
  final TextEditingController _pinController = TextEditingController();
  int _secondsRemaining = 30;
  Timer? _timer;
  bool _canResend = false;
  bool _isVerifying = false;

  @override
  void initState() {
    super.initState();
    _startTimer();
  }

  void _startTimer() {
    setState(() {
      _secondsRemaining = 30;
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

  void _resendOtp() async {
    if (!_canResend) return;
    final phone = widget.phone ?? '';
    final authVm = context.read<AuthViewModel>();
    final success = await authVm.sendOtp(phone);
    if (!mounted) return;
    if (success) {
      AppToast.success(
        context,
        'New OTP sent successfully to +91 $phone',
      );
      _startTimer();
    } else {
      AppToast.error(
        context,
        authVm.errorMessage ?? 'Failed to resend OTP',
      );
    }
  }

  void _verifyOtp() async {
    final pin = _pinController.text.trim();
    if (pin.length < 6) {
      AppToast.error(
        context,
        'Please enter the complete 6-digit OTP',
      );
      return;
    }

    setState(() => _isVerifying = true);

    final phone = widget.phone ?? '';
    final authVm = context.read<AuthViewModel>();
    final success = await authVm.verifyOtp(phone, pin);

    if (!mounted) return;
    setState(() => _isVerifying = false);

    if (success) {
      AppToast.success(
        context,
        'Mobile verified successfully! Welcome to ${AppConstants.appName}.',
      );

      context.go('/portal/dashboard');
    } else {
      AppToast.error(
        context,
        authVm.errorMessage ?? 'Invalid OTP. Please try again.',
      );
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pinController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final defaultPinTheme = PinTheme(
      width: 48,
      height: 52,
      textStyle: AppFont.style(fontSize: 20, fontWeight: FontWeight.w700, color: AppColors.primaryDark),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppColors.radiusXS),
        border: Border.all(color: AppColors.border, width: 1.5),
      ),
    );

    final focusedPinTheme = defaultPinTheme.copyWith(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppColors.radiusXS),
        border: Border.all(color: AppColors.primary, width: 2),
      ),
    );

    final submittedPinTheme = defaultPinTheme.copyWith(
      decoration: BoxDecoration(
        color: AppColors.primarySubtle,
        borderRadius: BorderRadius.circular(AppColors.radiusXS),
        border: Border.all(color: AppColors.primary, width: 1.5),
      ),
    );

    final formattedPhone = widget.phone != null && widget.phone!.length == 10
        ? '${widget.phone!.substring(0, 5)} ${widget.phone!.substring(5)}'
        : (widget.phone ?? '98765 43210');

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (context.canPop()) {
          context.pop();
        } else {
          context.go('/auth/login');
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(AppColors.radiusM),
                  border: Border.all(color: AppColors.border),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primaryDark.withValues(alpha: 0.06),
                      blurRadius: 20,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const BrandLogo(size: 40),
                    const SizedBox(height: 28),
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: AppColors.secondarySubtle,
                        borderRadius: BorderRadius.circular(28),
                      ),
                      child: const Icon(LucideIcons.shieldCheck, color: AppColors.secondary, size: 28),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      'Verify Mobile Number',
                      style: AppFont.style(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primaryDark,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Enter the 6-digit verification code sent to\n+91 $formattedPhone',
                      textAlign: TextAlign.center,
                      style: AppFont.style(fontSize: 13, color: AppColors.textSecondary, height: 1.4),
                    ),
                    const SizedBox(height: 32),

                    // 6-digit Pinput
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Semantics(
                        label: 'Enter 6-digit verification code',
                        child: Pinput(
                          length: 6,
                          controller: _pinController,
                          defaultPinTheme: defaultPinTheme,
                          focusedPinTheme: focusedPinTheme,
                          submittedPinTheme: submittedPinTheme,
                          pinputAutovalidateMode: PinputAutovalidateMode.onSubmit,
                          showCursor: true,
                          onCompleted: (_) => _verifyOtp(),
                        ),
                      ),
                    ),
                    const SizedBox(height: 28),

                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: _isVerifying ? null : _verifyOtp,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(AppColors.radiusPill),
                          ),
                        ),
                        child: _isVerifying
                            ? const SizedBox(
                                height: 20,
                                width: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : Text(
                                'Verify & Proceed',
                                style: AppFont.style(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(height: 24),

                    // Resend Timer Row
                    Wrap(
                      alignment: WrapAlignment.center,
                      children: [
                        Text(
                          'Didn\'t receive code? ',
                          style: AppFont.style(fontSize: 13, color: AppColors.textSecondary),
                        ),
                        if (!_canResend)
                          Text(
                            'Resend in ${_secondsRemaining}s',
                            style: AppFont.style(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.primary),
                          )
                        else
                          InkWell(
                            onTap: _resendOtp,
                            child: Text(
                              'Resend OTP',
                              style: AppFont.style(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.primary),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Change number
                    TextButton(
                      onPressed: () {
                        if (context.canPop()) {
                          context.pop();
                        } else {
                          context.go('/auth/login');
                        }
                      },
                      child: Text(
                        'Change Mobile Number',
                        style: AppFont.style(fontSize: 13, fontWeight: FontWeight.w600),
                      ),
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
}
