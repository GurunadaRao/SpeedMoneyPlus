import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_theme.dart';
import '../../../../core/widgets/auth_shell.dart';
import '../../../../core/widgets/primary_pill_button.dart';
import '../../../security/presentation/biometric_provider.dart';
import '../onboarding_providers.dart';

/// Runs the atomic `finalize` call automatically; offers a retry if it fails. On success the server
/// reports `completed` and the router moves on to the dashboard.
class FinalizeStep extends ConsumerStatefulWidget {
  const FinalizeStep({super.key});

  @override
  ConsumerState<FinalizeStep> createState() => _FinalizeStepState();
}

class _FinalizeStepState extends ConsumerState<FinalizeStep> {
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  Future<void> _run() async {
    setState(() => _error = null);
    final bio = ref.read(biometricProvider);
    try {
      await ref.read(onboardingProvider.notifier).finalize(biometricCapable: bio.available, biometricEnabled: bio.enabled);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
      if (e.code == 'ONBOARDING_OUT_OF_ORDER') ref.read(onboardingProvider.notifier).refresh();
    } catch (_) {
      // Anything else (e.g. device/package info unavailable) must not leave the spinner running forever.
      if (mounted) setState(() => _error = 'Something went wrong. Please try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return StepScaffold(
      fallbackIcon: LucideIcons.badgeCheck,
      title: 'Almost there',
      subtitle: _error ?? 'Setting up your SpeedMoney account...',
      child: _error == null
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(child: CircularProgressIndicator(color: AppColors.primary)),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PrimaryPillButton(label: 'Try again', onPressed: _run),
                const SizedBox(height: 12),
                Text('Your details are saved.', textAlign: TextAlign.center, style: AppFont.style(fontSize: 13, color: AppColors.textSecondary)),
              ],
            ),
    );
  }
}
