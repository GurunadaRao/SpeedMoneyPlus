import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/ui/app_alert.dart';
import '../../../../core/ui/app_button.dart';
import '../../../../core/widgets/brand_logo.dart';
import '../auth_providers.dart';

/// Admin sign-in (archive: AdminLoginScreen): logo, "Admin Sign In", pill fields, Sign In. When the admin has two-step
/// sign-in on, the same card asks for the authenticator code (or a recovery code). Validation here is only for
/// convenience; the server is the authority.
class AdminLoginScreen extends ConsumerStatefulWidget {
  const AdminLoginScreen({super.key});

  @override
  ConsumerState<AdminLoginScreen> createState() => _AdminLoginScreenState();
}

class _AdminLoginScreenState extends ConsumerState<AdminLoginScreen> {
  static final _emailRe = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  final _emailFocus = FocusNode();
  final _passwordFocus = FocusNode();
  final _codeFocus = FocusNode();
  bool _obscure = true;
  bool _useRecovery = false;
  String? _emailError;
  String? _passwordError;
  String? _codeError;

  @override
  void initState() {
    super.initState();
    for (final c in [_email, _password, _code]) {
      c.addListener(() => ref.read(adminLoginControllerProvider.notifier).clearError());
    }
    for (final f in [_emailFocus, _passwordFocus, _codeFocus]) {
      f.addListener(() => setState(() {})); // focus ring colour
    }
  }

  @override
  void dispose() {
    for (final c in [_email, _password, _code]) {
      c.dispose();
    }
    for (final f in [_emailFocus, _passwordFocus, _codeFocus]) {
      f.dispose();
    }
    super.dispose();
  }

  Future<void> _signIn() async {
    final email = _email.text.trim();
    setState(() {
      _emailError = email.isEmpty ? 'Enter your email' : (_emailRe.hasMatch(email) ? null : 'Enter a valid email');
      _passwordError = _password.text.isEmpty ? 'Enter your password' : null;
    });
    if (_emailError != null || _passwordError != null) return;
    TextInput.finishAutofillContext();
    await ref.read(adminLoginControllerProvider.notifier).submit(email: email, password: _password.text);
    if (mounted && ref.read(adminLoginControllerProvider.notifier).awaitingSecondStep) _codeFocus.requestFocus();
  }

  Future<void> _verify() async {
    final code = _code.text.trim().replaceAll(' ', '');
    final valid = _useRecovery ? code.length >= 8 : RegExp(r'^\d{6}$').hasMatch(code);
    setState(() => _codeError = valid ? null : (_useRecovery ? 'Enter a recovery code' : 'Enter the 6-digit code'));
    if (!valid) return;
    await ref.read(adminLoginControllerProvider.notifier).verifyTwoFactor(
          code: _useRecovery ? null : code,
          recoveryCode: _useRecovery ? code : null,
        );
  }

  void _forgotPassword() => showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Forgot your password?'),
          content: const Text(
            'For security, admin passwords are reset by a super admin. Ask them to set a new password for you from '
            'Staff Security, then sign in with it.',
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final login = ref.watch(adminLoginControllerProvider);
    final controller = ref.read(adminLoginControllerProvider.notifier);
    final busy = login.isLoading;
    final error = login.error;
    final secondStep = controller.awaitingSecondStep;
    final isDesktop = MediaQuery.sizeOf(context).width >= 600;

    return Scaffold(
      backgroundColor: isDesktop ? Theme.of(context).colorScheme.primaryContainer : Theme.of(context).colorScheme.surface,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            padding: EdgeInsets.symmetric(horizontal: isDesktop ? 20 : 24, vertical: isDesktop ? 24 : 12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Container(
                padding: EdgeInsets.all(isDesktop ? 32 : 8),
                decoration: isDesktop ? BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerLowest, borderRadius: BorderRadius.circular(AppRadius.xl)) : null,
                child: AutofillGroup(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 8),
                      const Center(child: BrandLogo(size: 48, showWordmark: true)),
                      const SizedBox(height: 20),
                      Center(
                        child: Text(
                          secondStep ? 'Two-step Verification' : 'Admin Sign In',
                          style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.primary),
                        ),
                      ),
                      if (secondStep) ...[
                        const SizedBox(height: 8),
                        Text(
                          _useRecovery
                              ? 'Enter one of your one-time recovery codes.'
                              : 'Enter the 6-digit code from your authenticator app.',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                        ),
                      ],
                      const SizedBox(height: 28),
                      if (error != null) ...[
                        _ErrorBanner(message: error is ApiException ? error.message : 'Something went wrong. Please try again.'),
                        const SizedBox(height: 16),
                      ],
                      ...secondStep ? _secondStep(busy) : _firstStep(busy),
                      const SizedBox(height: 12),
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

  List<Widget> _firstStep(bool busy) => [
        _PillField(
          controller: _email,
          focusNode: _emailFocus,
          label: 'Email',
          hint: 'Work email',
          icon: LucideIcons.mail,
          error: _emailError,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          textInputAction: TextInputAction.next,
          onSubmitted: (_) => _passwordFocus.requestFocus(),
        ),
        const SizedBox(height: 16),
        _PillField(
          controller: _password,
          focusNode: _passwordFocus,
          label: 'Password',
          hint: 'Password',
          icon: LucideIcons.lock,
          error: _passwordError,
          obscureText: _obscure,
          autofillHints: const [AutofillHints.password],
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _signIn(),
          trailing: IconButton(
            tooltip: _obscure ? 'Show password' : 'Hide password',
            icon: Icon(_obscure ? LucideIcons.eyeOff : LucideIcons.eye, size: 20, color: AppColors.textMuted),
            onPressed: () => setState(() => _obscure = !_obscure),
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: busy ? null : _forgotPassword,

            child: Text('Forgot Password?', style: Theme.of(context).textTheme.labelMedium?.copyWith(color: Theme.of(context).colorScheme.primary)),
          ),
        ),
        const SizedBox(height: 18),
        _PrimaryButton(label: 'Sign In', busy: busy, onPressed: _signIn),
      ];

  List<Widget> _secondStep(bool busy) => [
        _PillField(
          controller: _code,
          focusNode: _codeFocus,
          label: _useRecovery ? 'Recovery code' : 'Authentication code',
          hint: _useRecovery ? 'Recovery code' : '6-digit code',
          icon: _useRecovery ? LucideIcons.keyRound : LucideIcons.shieldCheck,
          error: _codeError,
          keyboardType: _useRecovery ? TextInputType.visiblePassword : TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          textInputAction: TextInputAction.done,
          inputFormatters: _useRecovery ? null : [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
          onSubmitted: (_) => _verify(),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: busy
                ? null
                : () => setState(() {
                      _useRecovery = !_useRecovery;
                      _code.clear();
                      _codeError = null;
                    }),
            child: Text(_useRecovery ? 'Use authenticator code' : 'Use a recovery code',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(color: Theme.of(context).colorScheme.primary)),
          ),
        ),
        const SizedBox(height: 18),
        _PrimaryButton(label: 'Verify', busy: busy, onPressed: _verify),
        const SizedBox(height: 8),
        TextButton(
          onPressed: busy
              ? null
              : () {
                  _code.clear();
                  setState(() => _useRecovery = false);
                  ref.read(adminLoginControllerProvider.notifier).cancelTwoFactor();
                },
          child: Text('Back to sign in', style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ),
      ];
}

class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({required this.label, required this.busy, required this.onPressed});

  final String label;
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) =>
      AppButton(label: label, size: AppButtonSize.lg, expanded: true, isLoading: busy, onPressed: busy ? null : onPressed);
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => AppAlert(title: message, tone: AppAlertTone.danger);
}
/// Pill-shaped text field with a leading icon (archive design). [label] names the field for screen readers and tests.
class _PillField extends StatelessWidget {
  const _PillField({
    required this.controller,
    required this.focusNode,
    required this.label,
    required this.hint,
    required this.icon,
    this.error,
    this.obscureText = false,
    this.keyboardType,
    this.autofillHints,
    this.textInputAction,
    this.onSubmitted,
    this.trailing,
    this.inputFormatters,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String label;
  final String hint;
  final IconData icon;
  final String? error;
  final bool obscureText;
  final TextInputType? keyboardType;
  final Iterable<String>? autofillHints;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;
  final Widget? trailing;
  final List<TextInputFormatter>? inputFormatters;

  @override
  Widget build(BuildContext context) {
    final hasError = error != null;
    final focused = focusNode.hasFocus;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        height: 56,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(AppColors.radiusPill),
          border: Border.all(color: hasError ? AppColors.danger : (focused ? AppColors.primary : AppColors.border), width: focused || hasError ? 1.5 : 1),
        ),
        child: Row(children: [
          Icon(icon, size: 20, color: AppColors.textMuted),
          const SizedBox(width: 12),
          Expanded(
            child: Semantics(
              label: label,
              textField: true,
              child: TextFormField(
                controller: controller,
                focusNode: focusNode,
                obscureText: obscureText,
                keyboardType: keyboardType,
                autofillHints: autofillHints,
                textInputAction: textInputAction,
                onFieldSubmitted: onSubmitted,
                inputFormatters: inputFormatters,
                style: Theme.of(context).textTheme.bodyLarge,
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  errorBorder: InputBorder.none,
                  focusedErrorBorder: InputBorder.none,
                  filled: false,
                  contentPadding: const EdgeInsets.symmetric(vertical: 16),
                  hintText: hint,
                  hintStyle: Theme.of(context).textTheme.bodyLarge?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ),
            ),
          ),
          ?trailing,
        ]),
      ),
      if (hasError)
        Padding(
          padding: const EdgeInsets.only(left: 20, top: 6),
          child: Text(error!, style: Theme.of(context).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w500, color: Theme.of(context).colorScheme.error)),
        ),
    ]);
  }
}
