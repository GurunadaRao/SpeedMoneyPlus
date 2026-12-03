import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/widgets/app_toast.dart';
import '../../../../core/widgets/auth_shell.dart';
import '../../../../core/widgets/primary_pill_button.dart';
import '../../domain/auth_repository.dart';
import '../auth_providers.dart';
import '../widgets/password_form.dart';
import '../widgets/phone_verify_flow.dart';

/// Forgot password: verify the registered mobile → set a new password → signed in with it. Other devices are
/// signed out by the server (their sessions are revoked).
class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  ConsumerState<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  String? _phoneProof;
  bool _busy = false;

  void _back() {
    if (_busy) return;
    if (_phoneProof != null) return setState(() => _phoneProof = null);
    context.canPop() ? context.pop() : context.go(AppRoutes.login);
  }

  Future<void> _reset(String newPassword) async {
    if (_busy) return;
    setState(() => _busy = true);
    final repo = ref.read(authRepositoryProvider);
    try {
      final email = await repo.resetPassword(phoneProof: _phoneProof!, newPassword: newPassword);
      AppToast.success('Password updated.');
      try {
        await repo.signInWithPassword(email, newPassword); // the router moves on once signed in
      } on ApiException {
        if (mounted) context.go(AppRoutes.login); // password is changed either way; sign in by hand
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      AppToast.error(e.message);
      if (e.code == 'INVALID_PROOF') setState(() => _phoneProof = null); // expired: verify again
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The number is already verified, so the user may keep their old password and go straight in.
  Future<void> _skip() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(authRepositoryProvider).signInWithResetProof(_phoneProof!); // the router moves on once signed in
      AppToast.success('Signed in successfully. Welcome back.');
    } on ApiException catch (e) {
      if (!mounted) return;
      AppToast.error(e.message);
      if (e.code == 'INVALID_PROOF') setState(() => _phoneProof = null); // expired: verify again
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AuthShell(
      onBack: _back,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        child: _phoneProof == null
            ? PhoneVerifyFlow(
                key: const ValueKey('phone'),
                purpose: OtpPurpose.reset,
                title: 'Forgot Password',
                subtitle: 'Enter the mobile number registered with your account',
                onVerified: (proof, _) async => setState(() => _phoneProof = proof),
              )
            : StepScaffold(
                key: const ValueKey('password'),
                fallbackIcon: LucideIcons.lockKeyhole,
                title: 'Set New Password',
                subtitle: 'Choose a new password, or skip and sign in with your current one',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    PasswordForm(submitLabel: 'Update Password', busy: _busy, onSubmit: _reset),
                    const SizedBox(height: 8),
                    SecondaryPillButton(label: 'Skip & Sign In', onPressed: _busy ? null : _skip),
                  ],
                ),
              ),
      ),
    );
  }
}
