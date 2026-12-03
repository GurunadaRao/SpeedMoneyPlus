import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/app_toast.dart';
import '../../../../core/widgets/auth_shell.dart';
import '../../../../core/widgets/primary_pill_button.dart';
import '../../../security/presentation/biometric_provider.dart';
import '../onboarding_providers.dart';

/// Shown, skippable; either answer is recorded as `biometricDecided` (decision #5).
/// On a device that can't do biometrics the answer is "no" without bothering the user.
class BiometricStep extends ConsumerStatefulWidget {
  const BiometricStep({super.key});

  @override
  ConsumerState<BiometricStep> createState() => _BiometricStepState();
}

class _BiometricStepState extends ConsumerState<BiometricStep> {
  bool _busy = false;
  bool _autoSkipped = false;
  String? _autoError; // set when the automatic "no biometrics" answer could not be saved

  Future<void> _decide(bool enable) async {
    if (_busy) return;
    setState(() => _busy = true);
    final bio = ref.read(biometricProvider.notifier);
    try {
      if (enable) {
        final label = ref.read(biometricProvider).label;
        final ok = await bio.authenticate('Confirm your $label to enable SpeedMoney Screen Lock');
        if (!ok) {
          if (mounted) AppToast.error('$label was not confirmed. Try again or skip for now.');
          return;
        }
      }
      await ref.read(onboardingProvider.notifier).submitBiometric(enabled: enable);
      await bio.setEnabled(enable); // device-side switch, only after the server accepted the decision
    } on ApiException catch (e) {
      if (!mounted) return;
      AppToast.error(e.message);
      setState(() => _autoError = e.message);
      if (e.code == 'ONBOARDING_OUT_OF_ORDER') ref.read(onboardingProvider.notifier).refresh();
    } catch (_) {
      if (!mounted) return;
      AppToast.error('Something went wrong. Please try again.');
      setState(() => _autoError = 'Something went wrong. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bio = ref.watch(biometricProvider);

    if (bio.loaded && !bio.available && !_autoSkipped) {
      _autoSkipped = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _decide(false);
      });
    }
    if (bio.loaded && !bio.available && _autoError != null) {
      // The automatic skip failed (e.g. server unreachable): offer a retry instead of spinning forever.
      return StepScaffold(
        fallbackIcon: LucideIcons.wifiOff,
        title: 'Secure Your Account',
        subtitle: _autoError!,
        child: PrimaryPillButton(
          label: 'Try again',
          loading: _busy,
          onPressed: () {
            setState(() => _autoError = null);
            _decide(false);
          },
        ),
      );
    }
    if (!bio.loaded || !bio.available) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 80),
        child: Center(child: CircularProgressIndicator(color: AppColors.primary)),
      );
    }

    return StepScaffold(
      illustration: 'assets/images/illustrations/register_biometric.png',
      fallbackIcon: LucideIcons.fingerprint,
      title: 'Secure Your Account',
      subtitle: 'Protect SpeedMoney with ${bio.label} so only you can open it',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 12),
          PrimaryPillButton(label: 'Enable ${bio.label}', loading: _busy, onPressed: () => _decide(true)),
          const SizedBox(height: 16),
          SecondaryPillButton(label: 'Skip for now', onPressed: _busy ? null : () => _decide(false)),
        ],
      ),
    );
  }
}
