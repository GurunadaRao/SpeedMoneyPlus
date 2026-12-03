import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:sm_customer/app/theme/app_text_theme.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:sm_customer/features/auth/presentation/viewmodels/biometric_security_viewmodel.dart';
import 'package:sm_customer/features/auth/presentation/viewmodels/auth_viewmodel.dart';

/// PhonePe-style Biometric authentication lock screen curtain with password fallback.
class AppLockScreen extends StatefulWidget {
  final VoidCallback? onUnlocked;

  const AppLockScreen({super.key, this.onUnlocked});

  @override
  State<AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends State<AppLockScreen> {
  static const Color _primary = Color(0xFF00B074);
  static const Color _secondary = Color(0xFF0B2545);
  static const Color _onSurfaceVariant = Color(0xFF475569);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _triggerBiometrics();
    });
  }

  Future<void> _triggerBiometrics() async {
    final bioVm = context.read<BiometricSecurityViewModel>();
    final success = await bioVm.unlockWithBiometrics();
    if (success && mounted) {
      widget.onUnlocked?.call();
    }
  }

  Future<void> _handleFallbackLogin() async {
    final bioVm = context.read<BiometricSecurityViewModel>();
    final authVm = context.read<AuthViewModel>();
    bioVm.unlockSilently();
    await authVm.logout();
    if (!mounted) return;
    context.go('/auth/login');
  }

  @override
  Widget build(BuildContext context) {
    final bioVm = context.watch<BiometricSecurityViewModel>();
    final label = bioVm.biometricTypeLabel;

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32.0, vertical: 24.0),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      color: _primary.withValues(alpha: 0.1),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      LucideIcons.shieldCheck,
                      color: _primary,
                      size: 36,
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'SpeedMoney Locked',
                    style: AppFont.style(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: _secondary,
                      letterSpacing: -0.5,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Confirm your $label to continue',
                    textAlign: TextAlign.center,
                    style: AppFont.style(
                      fontSize: 14,
                      color: _onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 36),
                  SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: ElevatedButton.icon(
                      onPressed: bioVm.isAuthenticating ? null : _triggerBiometrics,
                      icon: const Icon(LucideIcons.fingerprint, size: 20),
                      label: Text(
                        'Unlock with $label',
                        style: AppFont.style(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _primary,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(26),
                        ),
                        elevation: 0,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextButton(
                    onPressed: _handleFallbackLogin,
                    child: Text(
                      'Use password / Sign in as different user',
                      style: AppFont.style(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: _onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
