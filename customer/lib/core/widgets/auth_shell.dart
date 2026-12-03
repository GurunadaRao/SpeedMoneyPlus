import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_text_theme.dart';

/// Page chrome shared by login / OTP / onboarding (source: the identical Scaffold + card block in each screen).
/// Phones get the plain background; wide screens get the centered elevated card.
class AuthShell extends StatelessWidget {
  const AuthShell({super.key, required this.child, this.maxWidth = 420, this.onBack});

  final Widget child;
  final double maxWidth;

  /// Handles the system back button. Null = back is blocked (e.g. mid-onboarding).
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final isDesktop = MediaQuery.sizeOf(context).width >= 600;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) onBack?.call();
      },
      child: Scaffold(
        backgroundColor: isDesktop ? AppColors.primarySubtle : AppColors.background,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.symmetric(horizontal: isDesktop ? 20 : 24, vertical: isDesktop ? 24 : 16),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: Container(
                  padding: EdgeInsets.symmetric(horizontal: isDesktop ? 28 : 8, vertical: isDesktop ? 28 : 12),
                  decoration: isDesktop
                      ? BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(32),
                          border: Border.all(color: AppColors.border.withValues(alpha: 0.4)),
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.secondary.withValues(alpha: 0.06),
                              blurRadius: 32,
                              offset: const Offset(0, 12),
                            ),
                          ],
                        )
                      : null,
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Illustration + title + subtitle header, then the step body. The source's illustration PNGs were not
/// provided, so a missing asset falls back to [fallbackIcon] in a soft circle (the source's own error fallback idea).
class StepScaffold extends StatelessWidget {
  const StepScaffold({
    super.key,
    required this.title,
    required this.subtitle,
    required this.child,
    this.illustration,
    this.fallbackIcon = LucideIcons.shieldCheck,
  });

  final String title;
  final String subtitle;
  final Widget child;
  final String? illustration;
  final IconData fallbackIcon;

  static final _title = AppFont.style(fontSize: 24, fontWeight: FontWeight.w700, color: AppColors.secondary, letterSpacing: -0.5);
  static final _sub = AppFont.style(fontSize: 14, color: AppColors.textSecondary, height: 1.4);

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        RepaintBoundary(
          child: Column(
            children: [
              SizedBox(
                height: 130,
                child: illustration == null
                    ? _fallback()
                    : Image.asset(illustration!, fit: BoxFit.contain, errorBuilder: (_, _, _) => _fallback()),
              ),
              const SizedBox(height: 24),
              Text(title, textAlign: TextAlign.center, style: _title),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(subtitle, textAlign: TextAlign.center, style: _sub),
              ),
            ],
          ),
        ),
        const SizedBox(height: 32),
        child,
      ],
    );
  }

  Widget _fallback() => Center(
        child: Container(
          width: 104,
          height: 104,
          decoration: const BoxDecoration(color: AppColors.primarySubtle, shape: BoxShape.circle),
          child: Icon(fallbackIcon, size: 44, color: AppColors.primary),
        ),
      );
}
