import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/platform/identity_hints.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/widgets/app_toast.dart';
import '../../../../core/widgets/auth_shell.dart';
import '../../../../core/widgets/otp_entry.dart';
import '../../../../core/widgets/pill_field.dart';
import '../../../../core/widgets/primary_pill_button.dart';
import '../../domain/auth_repository.dart';
import '../auth_providers.dart';
import '../widgets/password_form.dart';
import '../widgets/phone_verify_flow.dart';
import 'login_screen.dart' show emailRe;

enum _Stage { phone, email, password }

/// Sign-up: mobile OTP → email OTP → password. One server call then creates the whole account (user, role claim,
/// profile, onboarding session) and signs this device in; the router continues with onboarding (details, address…).
class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  var _stage = _Stage.phone;
  String? _phoneProof;
  String? _emailProof;

  // email stage
  final _email = TextEditingController();
  final _emailFocus = FocusNode();
  String? _emailChallenge; // non-null = code sent
  String? _emailError;
  bool _busy = false;

  AuthRepository get _repo => ref.read(authRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _email.addListener(() {
      if (_emailError != null) setState(() => _emailError = null);
    });
  }

  @override
  void dispose() {
    _email.dispose();
    _emailFocus.dispose();
    super.dispose();
  }

  void _restart(String message) {
    AppToast.error(message);
    setState(() {
      _stage = _Stage.phone;
      _phoneProof = _emailProof = _emailChallenge = null;
    });
  }

  void _back() {
    if (_busy) return;
    switch (_stage) {
      case _Stage.phone:
        context.canPop() ? context.pop() : context.go(AppRoutes.login);
      case _Stage.email when _emailChallenge != null:
        setState(() => _emailChallenge = null);
      case _Stage.email:
        setState(() => _stage = _Stage.phone);
      case _Stage.password:
        setState(() => _stage = _Stage.email);
    }
  }

  Future<void> _phoneVerified(String proof, String _) async {
    setState(() {
      _phoneProof = proof;
      _stage = _Stage.email;
    });
  }

  Future<void> _sendEmailCode() async {
    final email = _email.text.trim().toLowerCase();
    if (email.isEmpty) return setState(() => _emailError = 'Tap above to choose your Google account');
    if (!emailRe.hasMatch(email)) return setState(() => _emailError = 'Enter a valid email address');
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final id = await _repo.startEmailOtp(_phoneProof!, email);
      if (mounted) setState(() => _emailChallenge = id);
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.code == 'INVALID_PROOF') return _restart('Your mobile verification expired. Please verify your number again.');
      if (e.code == 'EMAIL_IN_USE' || e.code == 'VALIDATION_ERROR') return setState(() => _emailError = e.message);
      final wait = e.retryAfterSec;
      AppToast.error(e.code == 'OTP_COOLDOWN' && wait != null ? 'Please wait ${wait}s before requesting another code.' : e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyEmail(String code) async {
    if (_busy || _stage != _Stage.email) return; // already accepted: the old screen is still animating out
    if (code.length < otpLength) return AppToast.error('Please enter the complete $otpLength-digit code');
    setState(() => _busy = true);
    try {
      final proof = await _repo.verifyEmailOtp(_emailChallenge!, code);
      if (!mounted) return;
      setState(() {
        _emailProof = proof;
        _stage = _Stage.password;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      AppToast.error(e.message);
      if (e.code == 'INVALID_PROOF' || e.code == 'OTP_ATTEMPTS_EXCEEDED') setState(() => _emailChallenge = null);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _resendEmail() async {
    try {
      await _repo.resendEmailOtp(_emailChallenge!);
      AppToast.success('Verification code resent.');
      return true;
    } on ApiException catch (e) {
      AppToast.error(e.message);
      return false;
    }
  }

  Future<void> _create(String password) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      // Safe to repeat: the server returns the same account if an earlier attempt already created it.
      await _repo.register(phoneProof: _phoneProof!, emailProof: _emailProof!, password: password);
      AppToast.success('Account created. Welcome to SpeedMoney.');
    } on ApiException catch (e) {
      if (!mounted) return;
      switch (e.code) {
        case 'INVALID_PROOF':
          _restart('Your verification expired. Please verify your number again.');
        case 'PHONE_IN_USE':
          AppToast.error(e.message);
          context.go(AppRoutes.login);
        case 'EMAIL_IN_USE':
          setState(() {
            _stage = _Stage.email;
            _emailChallenge = _emailProof = null;
            _emailError = e.message;
          });
        default:
          AppToast.error(e.message); // network / sign-in: stay here, Create Account retries safely
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The email comes only from the phone's Google account chooser; it cannot be typed or edited. Choosing again
  /// replaces it. The email code that follows still proves the person owns it.
  Future<void> _pickEmail() async {
    if (_busy) return;
    final email = await ref.read(identityHintsProvider).email();
    if (!mounted) return;
    if (email == null || email.trim().isEmpty) {
      return setState(() => _emailError = 'Choose a Google account on this phone to continue');
    }
    _email.text = email.trim().toLowerCase();
    setState(() => _emailError = null);
  }

  Widget _emailStage() {
    if (_emailChallenge != null) {
      return StepScaffold(
        key: const ValueKey('email-otp'),
        illustration: 'assets/images/illustrations/register_otp.png',
        fallbackIcon: LucideIcons.mailCheck,
        title: 'Verify Email Address',
        subtitle: 'Enter the $otpLength-digit code sent to ${_email.text.trim().toLowerCase()}',
        child: OtpEntry(
          busy: _busy,
          onVerify: _verifyEmail,
          onResend: _resendEmail,
          onChange: () => setState(() => _emailChallenge = null),
          changeLabel: 'Change Email Address',
          verifyLabel: 'Verify Code',
        ),
      );
    }
    return StepScaffold(
      key: const ValueKey('email-enter'),
      illustration: 'assets/images/illustrations/register_identity.png',
      fallbackIcon: LucideIcons.mail,
      title: 'Enter Email Address',
      subtitle: 'Choose the Google account on this phone. You will use this email to sign in',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PillField(
            controller: _email,
            focusNode: _emailFocus,
            icon: LucideIcons.mail,
            hint: 'Tap to choose your Google account',
            errorText: _emailError,
            readOnly: true, // from the Google account chooser only
            onTap: _pickEmail,
            suffixIcon: const Icon(LucideIcons.chevronDown, size: 18),
          ),
          const SizedBox(height: 32),
          PrimaryPillButton(label: 'Send Verification Code', loading: _busy, onPressed: _sendEmailCode),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Widget body = switch (_stage) {
      _Stage.phone => PhoneVerifyFlow(
          key: const ValueKey('phone'),
          purpose: OtpPurpose.register,
          title: 'Create Account',
          subtitle: 'Enter your mobile number to get started',
          onVerified: _phoneVerified,
          // Only on the mobile-number step: later steps of sign-up don't offer a switch to sign-in.
          entryFooter: Center(
            child: TextButton(
              onPressed: _busy ? null : () => context.go(AppRoutes.login),
              child: const Text('Already have an account? Sign in'),
            ),
          ),
        ),
      _Stage.email => KeyedSubtree(key: const ValueKey('email'), child: _emailStage()),
      _Stage.password => StepScaffold(
          key: const ValueKey('password'),
          illustration: 'assets/images/illustrations/register_biometric.png',
          fallbackIcon: LucideIcons.lockKeyhole,
          title: 'Set Password',
          subtitle: 'Sign in with ${_email.text.trim().toLowerCase()} and this password',
          child: PasswordForm(submitLabel: 'Create Account', busy: _busy, onSubmit: _create),
        ),
    };
    return AuthShell(
      onBack: _back,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnimatedSwitcher(duration: const Duration(milliseconds: 300), child: body),
        ],
      ),
    );
  }
}
