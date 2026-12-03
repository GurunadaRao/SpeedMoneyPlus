import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/state/app_state.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_theme.dart';
import '../../../../core/widgets/auth_shell.dart';
import '../../../../core/widgets/primary_pill_button.dart';
import '../../domain/onboarding_models.dart';
import '../onboarding_providers.dart';
import '../steps/address_step.dart';
import '../steps/biometric_step.dart';
import '../steps/details_step.dart';
import '../steps/finalize_step.dart';

/// Wizard container. Which step shows is decided by the *server's* status; this widget only maps
/// status → step widget and animates between them. The server FSM is forward-only, so there is no
/// "back" across steps (fixing details later goes through the profile edit-request flow).
class OnboardingScreen extends ConsumerWidget {
  const OnboardingScreen({super.key});

  static Widget _stepFor(OnboardingStatus status) => switch (status) {
        // Email is verified at sign-up, so onboarding starts at the details step (`mobileVerified` only exists on
        // sessions from the earlier phone-only sign-up).
        OnboardingStatus.mobileVerified || OnboardingStatus.emailVerified => const DetailsStep(),
        OnboardingStatus.profileCompleted => const AddressStep(),
        OnboardingStatus.addressCompleted => const BiometricStep(),
        OnboardingStatus.biometricDecided || OnboardingStatus.completed => const FinalizeStep(),
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final onboarding = ref.watch(onboardingProvider);

    final Widget body = onboarding.when(
      data: (snap) => snap == null
          ? const SizedBox.shrink()
          : AnimatedSwitcher(
              duration: const Duration(milliseconds: 350),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween<Offset>(begin: const Offset(0.05, 0), end: Offset.zero).animate(animation),
                  child: child,
                ),
              ),
              child: KeyedSubtree(key: ValueKey(snap.status), child: _stepFor(snap.status)),
            ),
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 120),
        child: Center(child: CircularProgressIndicator(color: AppColors.primary)),
      ),
      error: (e, _) => _LoadError(
        message: e is ApiException ? e.message : 'Something went wrong. Please try again.',
        onRetry: () => ref.read(onboardingProvider.notifier).refresh(),
      ),
    );

    return AuthShell(
      // Mid-onboarding there is nowhere to go back to; swallow the system back.
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          body,
          const SizedBox(height: 24),
          Center(
            child: TextButton(
              onPressed: () => ref.read(appSessionProvider.notifier).signOut(),
              child: Text(
                'Use a different number',
                style: AppFont.style(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LoadError extends StatelessWidget {
  const _LoadError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return StepScaffold(
      fallbackIcon: LucideIcons.wifiOff,
      title: 'Could not load your sign-up',
      subtitle: message,
      child: PrimaryPillButton(label: 'Try again', onPressed: onRetry),
    );
  }
}
