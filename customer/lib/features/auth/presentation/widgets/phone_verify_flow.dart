import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/platform/identity_hints.dart';
import '../../../../core/widgets/app_toast.dart';
import '../../../../core/widgets/auth_shell.dart';
import '../../../../core/widgets/otp_entry.dart';
import '../../../../core/widgets/pill_field.dart';
import '../../../../core/widgets/primary_pill_button.dart';
import '../../domain/auth_repository.dart';
import '../auth_providers.dart';

final _mobileRe = RegExp(r'^[6-9][0-9]{9}$');

/// Mobile number → 6-digit code, shared by sign-up and forgot password. Calls [onVerified] with the server's
/// single-use phone proof. Re-verifying an already verified code is harmless (the server answers it idempotently),
/// so if [onVerified] fails the user can simply tap Verify again.
class PhoneVerifyFlow extends ConsumerStatefulWidget {
  const PhoneVerifyFlow({
    super.key,
    required this.purpose,
    required this.title,
    required this.subtitle,
    required this.onVerified,
    this.entryFooter,
  });

  final OtpPurpose purpose;
  final String title;
  final String subtitle;
  final Future<void> Function(String phoneProof, String mobile) onVerified;

  /// Shown under Send OTP on the number-entry step only (not on the code step).
  final Widget? entryFooter;

  @override
  ConsumerState<PhoneVerifyFlow> createState() => _PhoneVerifyFlowState();
}

class _PhoneVerifyFlowState extends ConsumerState<PhoneVerifyFlow> {
  final _mobile = TextEditingController();
  final _focus = FocusNode();
  String? _proofId; // non-null = code sent, show the code entry
  String? _error;
  bool _busy = false;
  bool _verified = false; // once accepted, ignore taps on the screen while it animates out
  bool _manual = false; // the Google phone sheet was dismissed or skipped: the field takes typing

  @override
  void initState() {
    super.initState();
    _mobile.addListener(() {
      if (_error != null) setState(() => _error = null);
    });
  }

  @override
  void dispose() {
    _mobile.dispose();
    _focus.dispose();
    super.dispose();
  }

  AuthRepository get _repo => ref.read(authRepositoryProvider);

  /// Tapping the empty field shows the Google phone-number sheet; dismissing it switches to typing.
  Future<void> _pickPhone() async {
    await fillFromDevice(_mobile, ref.read(identityHintsProvider).phone, onFilled: _focus.unfocus);
    if (mounted && _mobile.text.isEmpty) setState(() => _manual = true);
  }

  void _typeManually() {
    setState(() => _manual = true);
    _focus.requestFocus();
  }

  Future<void> _send() async {
    final mobile = _mobile.text.trim();
    if (mobile.isEmpty) return setState(() => _error = 'Required');
    if (!_mobileRe.hasMatch(mobile)) return setState(() => _error = 'Invalid 10-digit number');
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final id = await _repo.startPhoneOtp(mobile, widget.purpose);
      if (mounted) setState(() => _proofId = id);
    } on ApiException catch (e) {
      if (!mounted) return;
      final wait = e.retryAfterSec;
      if (e.code == 'PHONE_IN_USE' || e.code == 'USER_NOT_FOUND' || e.code == 'VALIDATION_ERROR') {
        setState(() => _error = e.message);
      } else {
        AppToast.error(e.code == 'OTP_COOLDOWN' && wait != null ? 'Please wait ${wait}s before requesting another code.' : e.message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verify(String code) async {
    // The 6th digit auto-submits AND the button can be tapped in the same frame: `_busy` stops a second request.
    if (_busy || _verified) return;
    if (code.length < otpLength) return AppToast.error('Please enter the complete $otpLength-digit code');
    setState(() => _busy = true);
    try {
      final proof = await _repo.verifyPhoneOtp(_proofId!, code);
      await widget.onVerified(proof, _mobile.text.trim());
      _verified = true;
    } on ApiException catch (e) {
      if (!mounted) return;
      AppToast.error(e.message);
      // A dead challenge can't recover by retyping: go back and request a fresh code.
      if (e.code == 'INVALID_PROOF' || e.code == 'OTP_ATTEMPTS_EXCEEDED') setState(() => _proofId = null);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _resend() async {
    try {
      await _repo.resendPhoneOtp(_proofId!);
      AppToast.success('Verification code resent.');
      return true;
    } on ApiException catch (e) {
      AppToast.error(e.message);
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_proofId != null) {
      final m = _mobile.text.trim();
      return StepScaffold(
        key: const ValueKey('phone-otp'),
        illustration: 'assets/images/illustrations/register_otp.png',
        fallbackIcon: LucideIcons.messageSquare,
        title: 'Verify Phone',
        subtitle: 'Enter the $otpLength-digit code sent to +91 ${m.substring(0, 5)} ${m.substring(5)}',
        child: OtpEntry(
          busy: _busy,
          onVerify: _verify,
          onResend: _resend,
          onChange: () => setState(() => _proofId = null),
          changeLabel: 'Change Number',
        ),
      );
    }
    return StepScaffold(
      key: const ValueKey('phone-enter'),
      illustration: 'assets/images/illustrations/register_identity.png',
      fallbackIcon: LucideIcons.smartphone,
      title: widget.title,
      subtitle: widget.subtitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PillField(
            controller: _mobile,
            focusNode: _focus,
            icon: LucideIcons.phone,
            hint: '10-digit mobile number',
            errorText: _error,
            keyboardType: TextInputType.phone,
            maxLength: 10,
            prefixText: '+91 ',
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            textInputAction: TextInputAction.done,
            autofillHints: const [AutofillHints.telephoneNumberNational],
            onTap: _manual ? null : _pickPhone,
            onSubmitted: (_) => _send(),
          ),
          if (!_manual)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: _busy ? null : _typeManually, child: const Text('Enter number manually')),
            ),
          const SizedBox(height: 24),
          PrimaryPillButton(label: 'Send OTP', loading: _busy, onPressed: _send),
          if (widget.entryFooter != null) ...[const SizedBox(height: 16), widget.entryFooter!],
        ],
      ),
    );
  }
}
