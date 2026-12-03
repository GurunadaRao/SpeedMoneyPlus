import 'package:material_ui/material_ui.dart';
import '../theme/app_colors.dart';
import 'app_animations.dart';

enum AppDividerVariant { hairline, soft, accent, dotted }

class AppSectionDivider extends StatelessWidget {
  final AppDividerVariant variant;
  final double maxWidth;
  final String? label;
  final IconData? icon;
  final bool animated;

  const AppSectionDivider({
    super.key,
    this.variant = AppDividerVariant.soft,
    this.maxWidth = 1100,
    this.label,
    this.icon,
    this.animated = true,
  });

  // Quick presets
  const AppSectionDivider.hairline({super.key}) : variant = AppDividerVariant.hairline, maxWidth = double.infinity, label = null, icon = null, animated = false;
  const AppSectionDivider.softLabel({super.key, required String this.label, this.icon}) : variant = AppDividerVariant.soft, maxWidth = 1100, animated = true;
  const AppSectionDivider.accent({super.key}) : variant = AppDividerVariant.accent, maxWidth = 120, label = null, icon = null, animated = true;

  @override
  Widget build(BuildContext context) {
    final screenW = MediaQuery.of(context).size.width;
    final isMobile = screenW < 650;
    final enableAnim = animated && !MediaQuery.of(context).disableAnimations;

    Widget dividerCore;
    switch (variant) {
      case AppDividerVariant.hairline:
        dividerCore = Container(height: 1, color: AppColors.border);
        break;
      case AppDividerVariant.dotted:
        dividerCore = Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(24, (i) => Container(
            margin: EdgeInsets.only(right: i == 23 ? 0 : 8),
            width: 4, height: 4,
            decoration: BoxDecoration(color: AppColors.borderStrong.withValues(alpha: 0.35), shape: BoxShape.circle),
          )),
        );
        break;
      case AppDividerVariant.accent:
        dividerCore = Center(
          child: Container(
            width: 72, height: 3,
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [AppColors.primary, AppColors.accent]),
              borderRadius: BorderRadius.circular(100),
            ),
          ),
        );
        break;
      case AppDividerVariant.soft:
        if (label != null) {
          dividerCore = Row(
            children: [
              Expanded(child: Container(height: 1, decoration: BoxDecoration(gradient: LinearGradient(colors: [Colors.transparent, AppColors.border.withValues(alpha: 0.9)])))),
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 16),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(100),
                  border: Border.all(color: AppColors.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (icon != null) ...[Icon(icon, size: 12, color: AppColors.textSecondary), const SizedBox(width: 6)],
                    Text(label!, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.0, color: AppColors.textSecondary)),
                  ],
                ),
              ),
              Expanded(child: Container(height: 1, decoration: BoxDecoration(gradient: LinearGradient(colors: [AppColors.border.withValues(alpha: 0.9), Colors.transparent])))),
            ],
          );
        } else {
          dividerCore = Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: Container(
                height: 1,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Colors.transparent, AppColors.border.withValues(alpha: 0.8), Colors.transparent],
                    stops: const [0.0, 0.5, 1.0],
                  ),
                ),
              ),
            ),
          );
        }
        break;
    }

    final padded = Padding(
      padding: EdgeInsets.symmetric(vertical: isMobile ? 0 : 4, horizontal: variant == AppDividerVariant.hairline ? 0 : 24),
      child: variant == AppDividerVariant.hairline
          ? dividerCore
          : ConstrainedBox(
              constraints: BoxConstraints(maxWidth: variant == AppDividerVariant.dotted ? 320 : maxWidth + 48),
              child: dividerCore,
            ),
    );

    if (!enableAnim) return padded;
    return AppFadeSlide(
      delay: const Duration(milliseconds: 40),
      duration: const Duration(milliseconds: 550),
      offset: const Offset(0, 8),
      child: padded,
    );
  }
}

