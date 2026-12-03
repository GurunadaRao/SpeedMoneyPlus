import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/state/app_state.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_theme.dart';
import '../biometric_provider.dart';

/// Biometric lock curtain (source: AppLockScreen). OTP-only auth has no password, so the fallback signs out
/// and returns to the mobile-number screen instead of "use password".
class AppLockScreen extends ConsumerStatefulWidget {
  const AppLockScreen({super.key});

  @override
  ConsumerState<AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends ConsumerState<AppLockScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(biometricProvider.notifier).unlock();
    });
  }

  @override
  Widget build(BuildContext context) {
    final bio = ref.watch(biometricProvider);
    final label = bio.label;

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(color: AppColors.primary.withValues(alpha: 0.1), shape: BoxShape.circle),
                    child: const Icon(LucideIcons.shieldCheck, color: AppColors.primary, size: 36),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'SpeedMoney Locked',
                    style: AppFont.style(fontSize: 22, fontWeight: FontWeight.w700, color: AppColors.secondary, letterSpacing: -0.5),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Confirm your $label to continue',
                    textAlign: TextAlign.center,
                    style: AppFont.style(fontSize: 14, color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: 36),
                  SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: ElevatedButton.icon(
                      onPressed: bio.authenticating ? null : () => ref.read(biometricProvider.notifier).unlock(),
                      icon: const Icon(LucideIcons.fingerprint, size: 20),
                      label: Text('Unlock with $label', style: AppFont.style(fontSize: 15, fontWeight: FontWeight.w600, color: Colors.white)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextButton(
                    onPressed: () => ref.read(appSessionProvider.notifier).signOut(),
                    child: Text(
                      'Sign in as a different user',
                      style: AppFont.style(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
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
