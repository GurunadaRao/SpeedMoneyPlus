import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:sm_customer/app/theme/app_text_theme.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:sm_customer/core/utils/app_toast.dart';
import 'package:sm_customer/features/auth/presentation/viewmodels/auth_viewmodel.dart';

// ---------------------------------------------------------------------------
// Theme constants — declared once at file level so they are never re-allocated
// ---------------------------------------------------------------------------
const Color _primary = Color(0xFF00B074);
const Color _onPrimary = Color(0xFFFFFFFF);
const Color _primaryContainer = Color(0xFFE6F8F2);
const Color _secondary = Color(0xFF0B2545);
const Color _background = Color(0xFFF8FAFC);
const Color _surface = Color(0xFFFFFFFF);
const Color _onSurface = Color(0xFF0B2545);
const Color _onSurfaceVariant = Color(0xFF475569);
const Color _outline = Color(0xFFCBD5E1);
const Color _error = Color(0xFFBA1A1A);

// Pre-built TextStyles — never rebuilt at runtime
final TextStyle _tsBody15 = AppFont.style(
  fontSize: 15, fontWeight: FontWeight.w500, color: _onSurface);
final TextStyle _tsHint15 = AppFont.style(
  fontSize: 15, fontWeight: FontWeight.w400,
  color: _onSurfaceVariant.withValues(alpha: 0.6));
final TextStyle _tsTitle28 = AppFont.style(
  fontSize: 28, fontWeight: FontWeight.w700, color: _secondary, letterSpacing: -0.5);
final TextStyle _tsSub14 = AppFont.style(
  fontSize: 14, color: _onSurfaceVariant);
final TextStyle _tsBtn16 = AppFont.style(
  fontSize: 16, fontWeight: FontWeight.w700, color: _onPrimary, letterSpacing: 0.2);
final TextStyle _tsError12 = AppFont.style(
  fontSize: 12, fontWeight: FontWeight.w500, color: _error);
final TextStyle _tsLink14 = AppFont.style(
  fontSize: 14, color: _onSurfaceVariant);
final TextStyle _tsLinkBold14 = AppFont.style(
  fontSize: 14, fontWeight: FontWeight.w700, color: _primary);
final TextStyle _tsForgot13 = AppFont.style(
  fontSize: 13, fontWeight: FontWeight.w600, color: _primary);

// ---------------------------------------------------------------------------
// _SmartField — a stateless-ish input that only repaints its own border/icon.
// Parent only rebuilds when errorText or obscureText changes.
// ---------------------------------------------------------------------------
class _SmartField extends StatelessWidget {
  const _SmartField({
    required this.controller,
    required this.focusNode,
    required this.icon,
    required this.hint,
    this.errorText,
    this.keyboardType,
    this.textInputAction,
    this.autofillHints,
    this.onSubmitted,
    this.obscureNotifier,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final IconData icon;
  final String hint;
  final String? errorText;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final List<String>? autofillHints;
  final ValueChanged<String>? onSubmitted;
  // If provided this field is a password field; the notifier controls visibility.
  final ValueNotifier<bool>? obscureNotifier;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListenableBuilder(
          listenable: Listenable.merge([focusNode, if (obscureNotifier != null) obscureNotifier!]),
          builder: (_, __) {
            final hasFocus = focusNode.hasFocus;
            final isObscure = obscureNotifier?.value ?? false;
            return Container(
              height: 56,
              decoration: BoxDecoration(
                color: _surface,
                borderRadius: BorderRadius.circular(30),
                border: Border.all(
                  color: errorText != null
                      ? _error
                      : (hasFocus ? _primary : _outline),
                  width: hasFocus ? 1.5 : 1,
                ),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Icon(icon, size: 20,
                      color: hasFocus ? _primary : _onSurfaceVariant),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextFormField(
                      controller: controller,
                      focusNode: focusNode,
                      obscureText: isObscure,
                      keyboardType: keyboardType,
                      textInputAction: textInputAction,
                      autofillHints: autofillHints,
                      onFieldSubmitted: onSubmitted,
                      style: _tsBody15,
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
                        hintStyle: _tsHint15,
                      ),
                    ),
                  ),
                  if (obscureNotifier != null)
                    GestureDetector(
                      onTap: () => obscureNotifier!.value = !obscureNotifier!.value,
                      behavior: HitTestBehavior.opaque,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Icon(
                          obscureNotifier!.value ? LucideIcons.eyeOff : LucideIcons.eye,
                          size: 20, color: _onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
        if (errorText != null)
          Padding(
            padding: const EdgeInsets.only(left: 20, top: 6),
            child: Text(errorText!, style: _tsError12),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// LoginScreen
// ---------------------------------------------------------------------------
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _emailFocusNode = FocusNode();
  final _passwordFocusNode = FocusNode();

  /// ValueNotifier so toggling the eye icon never calls setState on this State.
  final _obscurePassword = ValueNotifier<bool>(true);

  bool _isSubmitting = false;
  String? _emailError;
  String? _passwordError;

  @override
  void initState() {
    super.initState();
    // Clear error inline without triggering a full rebuild — only clears if an
    // error is already shown (avoids the common "setState on every keypress" antipattern).
    _emailController.addListener(_clearEmailError);
    _passwordController.addListener(_clearPasswordError);
  }

  void _clearEmailError() {
    if (_emailError != null) setState(() => _emailError = null);
  }

  void _clearPasswordError() {
    if (_passwordError != null) setState(() => _passwordError = null);
  }

  @override
  void dispose() {
    _emailController.removeListener(_clearEmailError);
    _passwordController.removeListener(_clearPasswordError);
    _emailController.dispose();
    _passwordController.dispose();
    _emailFocusNode.dispose();
    _passwordFocusNode.dispose();
    _obscurePassword.dispose();
    super.dispose();
  }

  Future<void> _handleLogin() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;

    String? newEmailError;
    String? newPasswordError;

    if (email.isEmpty) {
      newEmailError = 'Required';
    } else {
      final isEmail = RegExp(r'^[\w-\.]+@([\w-]+\.)+[\w-]{2,4}$').hasMatch(email);
      if (!isEmail) {
        newEmailError = 'Enter your email address (mobile users sign in with OTP)';
      }
    }

    if (password.isEmpty) {
      newPasswordError = 'Required';
    } else if (password.length < 6) {
      newPasswordError = 'Password must be at least 6 characters';
    }

    setState(() {
      _emailError = newEmailError;
      _passwordError = newPasswordError;
    });

    if (newEmailError != null || newPasswordError != null) return;
    if (_isSubmitting) return;

    setState(() => _isSubmitting = true);
    final authVm = context.read<AuthViewModel>();
    final success = await authVm.login(email, password);
    if (!mounted) return;
    setState(() => _isSubmitting = false);

    if (success) {
      final user = authVm.currentUser;
      if (user != null && user.isAdmin) {
        await authVm.logout();
        if (!mounted) return;
        AppToast.error(context, 'Invalid email or password. Please try again.');
        return;
      }
      context.go('/portal/dashboard');
      AppToast.success(context, 'Signed in successfully. Welcome back.');
    } else {
      AppToast.error(
        context,
        authVm.errorMessage ?? 'Invalid email or password. Please try again.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final isDesktop = screenWidth >= 600;

    return Scaffold(
      backgroundColor: isDesktop ? _primaryContainer : _background,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: EdgeInsets.symmetric(
              horizontal: isDesktop ? 20 : 24,
              vertical: isDesktop ? 24 : 12,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: isDesktop ? 28 : 8,
                  vertical: isDesktop ? 28 : 8,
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
                    const SizedBox(height: 16),

                    // ── Static header: wrapped in RepaintBoundary so it is
                    //    never repainted when form fields update. ──────────
                    RepaintBoundary(
                      child: Column(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(24),
                            decoration: const BoxDecoration(
                              color: Color(0x0F00B074), // _primary @ 6%
                              shape: BoxShape.circle,
                            ),
                            child: Image.asset(
                              'assets/images/login-illustrations.png',
                              height: isDesktop ? 160 : 120,
                              fit: BoxFit.contain,
                            ),
                          ),
                          const SizedBox(height: 24),
                          Text('Welcome Back', style: _tsTitle28),
                          const SizedBox(height: 8),
                          Text('Sign in to continue to your account', style: _tsSub14),
                        ],
                      ),
                    ),

                    const SizedBox(height: 32),

                    // ── Form fields ────────────────────────────────────────
                    _SmartField(
                      controller: _emailController,
                      focusNode: _emailFocusNode,
                      icon: LucideIcons.mail,
                      hint: 'Email address (mobile users: use OTP)',
                      errorText: _emailError,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.email],
                      onSubmitted: (_) => _passwordFocusNode.requestFocus(),
                    ),

                    const SizedBox(height: 20),

                    _SmartField(
                      controller: _passwordController,
                      focusNode: _passwordFocusNode,
                      icon: LucideIcons.lock,
                      hint: 'Password',
                      errorText: _passwordError,
                      textInputAction: TextInputAction.done,
                      autofillHints: const [AutofillHints.password],
                      onSubmitted: (_) => _handleLogin(),
                      obscureNotifier: _obscurePassword,
                    ),

                    const SizedBox(height: 16),

                    // Forgot Password
                    Align(
                      alignment: Alignment.centerRight,
                      child: InkWell(
                        onTap: () => context.push('/auth/forgot-password'),
                        borderRadius: BorderRadius.circular(6),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          child: Text('Forgot password?', style: _tsForgot13),
                        ),
                      ),
                    ),

                    const SizedBox(height: 24),

                    // ── Primary button ─────────────────────────────────────
                    SizedBox(
                      width: double.infinity,
                      height: 56,
                      child: ElevatedButton(
                        onPressed: _isSubmitting ? null : _handleLogin,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _primary,
                          foregroundColor: _onPrimary,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(30),
                          ),
                        ),
                        child: _isSubmitting
                            ? const SizedBox(
                                width: 24, height: 24,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5, color: _onPrimary),
                              )
                            : Text('Sign In', style: _tsBtn16),
                      ),
                    ),

                    const SizedBox(height: 32),

                    // ── Footer ─────────────────────────────────────────────
                    Center(
                      child: Wrap(
                        alignment: WrapAlignment.center,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text("Don't have an account? ", style: _tsLink14),
                          InkWell(
                            onTap: () => context.push('/auth/register'),
                            borderRadius: BorderRadius.circular(4),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                              child: Text('Register now', style: _tsLinkBold14),
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 16),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}