import 'package:material_ui/material_ui.dart';
import '../theme/app_text_theme.dart';
import 'package:intl/intl.dart';
import '../theme/app_colors.dart';
import '../theme/app_motion.dart';

class CurrencyText extends StatelessWidget {
  final double amount;
  final double? fontSize;
  final FontWeight? fontWeight;
  final Color? color;
  final bool compact;
  final bool tabular;
  final bool animated;

  const CurrencyText(
    this.amount, {
    super.key,
    this.fontSize,
    this.fontWeight,
    this.color,
    this.compact = false,
    this.tabular = true,
    this.animated = false,
  });

  static final _fmt = NumberFormat.currency(
    locale: 'en_IN',
    symbol: '₹',
    decimalDigits: 0,
  );
  static final _fmtCompact = NumberFormat.compactCurrency(
    locale: 'en_IN',
    symbol: '₹',
    decimalDigits: 1,
  );

  @override
  Widget build(BuildContext context) {
    if (animated && !MediaQuery.of(context).disableAnimations) {
      return TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: amount, end: amount),
        duration: AppMotion.medium,
        curve: AppMotion.standardEasing,
        builder: (context, animatedValue, _) {
          final text =
              compact
                  ? _fmtCompact.format(animatedValue)
                  : _fmt.format(animatedValue);
          return Text(
            text,
            style: AppFont.style(
              fontSize: fontSize ?? 14,
              fontWeight: fontWeight ?? FontWeight.w700,
              color: color ?? Theme.of(context).colorScheme.onSurface,
              fontFeatures:
                  tabular ? [const FontFeature.tabularFigures()] : null,
            ),
            semanticsLabel: 'Rupees ${NumberFormat.decimalPattern('en_IN').format(amount.round())}',
          );
        },
      );
    }

    final text = compact ? _fmtCompact.format(amount) : _fmt.format(amount);
    return Text(
      text,
      style: AppFont.style(
        fontSize: fontSize ?? 14,
        fontWeight: fontWeight ?? FontWeight.w700,
        color: color ?? Theme.of(context).colorScheme.onSurface,
        fontFeatures: tabular ? [const FontFeature.tabularFigures()] : null,
      ),
      semanticsLabel: 'Rupees ${NumberFormat.decimalPattern('en_IN').format(amount.round())}',
    );
  }
}

class AppFieldLabel extends StatelessWidget {
  final String label;
  final bool required;
  final String? helper;

  const AppFieldLabel(
    this.label, {
    super.key,
    this.required = false,
    this.helper,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RichText(
          text: TextSpan(
            text: label,
            style: AppFont.style(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.primaryDark,
            ),
          ),
        ),
        if (helper != null) ...[
          const SizedBox(height: 2),
          Text(
            helper!,
            style: AppFont.style(
              fontSize: 12,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ],
    );
  }
}

class AppSectionHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final String? eyebrow;
  final Widget? action;
  final IconData? icon;

  const AppSectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.eyebrow,
    this.action,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final isMobile = MediaQuery.of(context).size.width < 600;

    return Semantics(
      header: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (eyebrow != null) ...[
            Text(
              eyebrow!.toUpperCase(),
              style: AppFont.style(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.1,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
          ],
          if (isMobile && action != null) ...[
            Row(
              children: [
                if (icon != null) ...[
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppColors.primarySubtle,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(icon, size: 18, color: AppColors.primary),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: AppFont.style(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primaryDark,
                          height: 1.2,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          subtitle!,
                          style: AppFont.style(
                            fontSize: 13,
                            color: AppColors.textSecondary,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            action!,
          ] else ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (icon != null) ...[
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppColors.primarySubtle,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(icon, size: 18, color: AppColors.primary),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: AppFont.style(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primaryDark,
                          height: 1.2,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          subtitle!,
                          style: AppFont.style(
                            fontSize: 13,
                            color: AppColors.textSecondary,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (action != null) ...[
                  const SizedBox(width: 16),
                  action!,
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}
