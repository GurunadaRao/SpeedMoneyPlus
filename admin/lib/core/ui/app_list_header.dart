import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_text_theme.dart';
import '../theme/app_tokens.dart';

/// Caption plus an optional action above a list. The action wraps below the caption when the row is too narrow
/// (phones, large text) instead of overflowing.
class AppListHeader extends StatelessWidget {
  const AppListHeader({super.key, required this.title, this.action});

  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.xs,
        children: [
          Text(title, style: AppFont.style(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 0.8, color: AppColors.textMuted)),
          ?action,
        ],
      );
}
