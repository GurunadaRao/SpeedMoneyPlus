import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_theme.dart';
import '../../../../core/widgets/app_toast.dart';
import '../../../../core/widgets/auth_shell.dart';
import '../../../../core/widgets/pill_field.dart';
import '../../../../core/widgets/primary_pill_button.dart';
import '../auth_providers.dart';

final emailRe = RegExp(r'^[\w.+\-]+@[a-zA-Z0-9\-]+(\.[a-zA-Z0-9\-]+)+$');

/// Email + password sign-in (source: archive `LoginScreen`), with the two ways out: Forgot password and Register.
/// The router takes over once Firebase reports a signed-in user (onboarding or the dashboard).
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  static final _title = AppFont.style(fontSize: 28, fontWeight: FontWeight.w700, color: AppColors.secondary, letterSpacing: -0.5);
  static final _sub = AppFont.style(fontSize: 14, color: AppColors.textSecondary);
  static final _link = AppFont.style(fontSize: 14, color: AppColors.textSecondary);
  static final _linkBold = AppFont.style(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.primary);
  static final _forgot = AppFont.style(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.primary);

  final _email = TextEditingController();
  final _password = TextEditingController();
  final _emailFocus = FocusNode();
  final _passwordFocus = FocusNode();
  bool _obscure = true;
  bool _busy = false;
  String? _emailError;
  String? _passwordError;

  @override
  void initState() {
    super.initState();
    _email.addListener(() {
      if (_emailError != null) setState(() => _emailError = null);
    });
    _password.addListener(() {
      if (_passwordError != null) setState(() => _passwordError = null);
    });
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _emailFocus.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    final email = _email.text.trim();
    final password = _password.text;
    setState(() {
      _emailError = email.isEmpty ? 'Required' : (emailRe.hasMatch(email) ? null : 'Enter a valid email address');
      _passwordError = password.isEmpty ? 'Required' : null;
    });
    if (_emailError != null || _passwordError != null || _busy) return;

    setState(() => _busy = true);
    try {
      await ref.read(authRepositoryProvider).signInWithPassword(email, password);
      if (mounted) AppToast.success('Signed in successfully. Welcome back.');
    } on ApiException catch (e) {
      if (mounted) AppToast.error(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDesktop = MediaQuery.sizeOf(context).width >= 600;
    return AuthShell(
      maxWidth: 400,
      onBack: () {}, // root screen: nothing to go back to
      child: AutofillGroup(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 16),
            RepaintBoundary(
              child: Column(
                children: [
                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: const BoxDecoration(color: Color(0x0F00B074), shape: BoxShape.circle),
                    child: Image.asset(
                      'assets/images/login-illustrations.png',
                      height: isDesktop ? 160 : 120,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const Icon(LucideIcons.lock, size: 48, color: AppColors.primary),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text('Welcome Back', textAlign: TextAlign.center, style: _title),
                  const SizedBox(height: 8),
                  Text('Sign in to continue to your account', textAlign: TextAlign.center, style: _sub),
                ],
              ),
            ),
            const SizedBox(height: 32),
            PillField(
              controller: _email,
              focusNode: _emailFocus,
              icon: LucideIcons.mail,
              hint: 'Email address',
              errorText: _emailError,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.email],
              onSubmitted: (_) => _passwordFocus.requestFocus(),
            ),
            const SizedBox(height: 20),
            PillField(
              controller: _password,
              focusNode: _passwordFocus,
              icon: LucideIcons.lock,
              hint: 'Password',
              errorText: _passwordError,
              obscureText: _obscure,
              suffixIcon: GestureDetector(
                onTap: () => setState(() => _obscure = !_obscure),
                behavior: HitTestBehavior.opaque,
                child: Icon(eyeIcon(_obscure), size: 20, color: AppColors.textSecondary),
              ),
              textInputAction: TextInputAction.done,
              autofillHints: const [AutofillHints.password],
              onSubmitted: (_) => _signIn(),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _busy ? null : () => context.push(AppRoutes.forgotPassword),
                child: Text('Forgot password?', style: _forgot),
              ),
            ),
            const SizedBox(height: 16),
            PrimaryPillButton(label: 'Sign In', loading: _busy, onPressed: _signIn),
            const SizedBox(height: 28),
            Center(
              child: Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text("Don't have an account? ", style: _link),
                  TextButton(
                    onPressed: _busy ? null : () => context.push(AppRoutes.register),
                    child: Text('Register now', style: _linkBold),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }
}
