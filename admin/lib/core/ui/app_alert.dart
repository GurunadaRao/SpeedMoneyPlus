import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/app_semantic_colors.dart';
import '../theme/app_tokens.dart';

enum AppAlertTone { info, success, warning, danger }

/// Persistent in-page message (Material 3 container roles, no border, no shadow). Use for a state the user
/// should keep seeing ("returned for correction", "under review"); use `AppToast` for a transient confirmation.
/// `AppBanner` is the design-system name.
class AppAlert extends StatelessWidget {
  final String title;
  final String? description;
  final AppAlertTone tone;
  final IconData? icon;
  final Widget? action;

  const AppAlert({
    super.key,
    required this.title,
    this.description,
    this.tone = AppAlertTone.info,
    this.icon,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final app = context.appColors;

    final (Color bg, Color fg, IconData defaultIcon) = switch (tone) {
      AppAlertTone.info => (cs.tertiaryContainer, cs.onTertiaryContainer, LucideIcons.info),
      AppAlertTone.success => (app.successContainer, app.onSuccessContainer, LucideIcons.checkCircle2),
      AppAlertTone.warning => (app.warningContainer, app.onWarningContainer, LucideIcons.alertTriangle),
      AppAlertTone.danger => (cs.errorContainer, cs.onErrorContainer, LucideIcons.alertCircle),
    };

    return Semantics(
      container: true,
      liveRegion: tone == AppAlertTone.danger || tone == AppAlertTone.warning,
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(color: bg, borderRadius: AppRadius.lgAll),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon ?? defaultIcon, size: AppIconSize.lg, color: fg),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleSmall?.copyWith(color: fg)),
                  if (description != null) ...[
                    const SizedBox(height: AppSpacing.xxs),
                    Text(description!, style: theme.textTheme.bodyMedium?.copyWith(color: fg)),
                  ],
                ],
              ),
            ),
            if (action != null) ...[
              const SizedBox(width: AppSpacing.sm),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

/// Design-system name for [AppAlert].
typedef AppBanner = AppAlert;
