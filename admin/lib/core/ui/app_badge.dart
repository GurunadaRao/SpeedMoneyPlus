import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/app_semantic_colors.dart';
import '../theme/app_tokens.dart';

enum AppBadgeTone { success, warning, danger, info, neutral, draft }

/// Status indicator: a small container with an icon and a text label, so meaning never depends on colour alone.
/// Colours come from the container roles of the theme. `AppStatusBadge` is the design-system name.
class AppBadge extends StatelessWidget {
  final String label;
  final AppBadgeTone tone;

  /// Overrides the tone's default icon.
  final IconData? icon;
  final bool pill;

  const AppBadge({
    super.key,
    required this.label,
    this.tone = AppBadgeTone.neutral,
    this.icon,
    this.pill = true,
  });

  /// Loan/stage status string to a badge (sentence-case labels).
  factory AppBadge.status(String status, {IconData? icon}) {
    switch (status) {
      case 'approved':
        return AppBadge(label: 'Approved', tone: AppBadgeTone.success, icon: icon);
      case 'rejected':
        return AppBadge(label: 'Rejected', tone: AppBadgeTone.danger, icon: icon);
      case 'underReview':
      case 'pending':
        return const AppBadge(label: 'Pending review', tone: AppBadgeTone.warning);
      case 'inProgress':
      case 'in_progress':
      case 'progress':
        return const AppBadge(label: 'In progress', tone: AppBadgeTone.info);
      case 'disbursed':
        return const AppBadge(label: 'Disbursed', tone: AppBadgeTone.success);
      case 'completed':
        return const AppBadge(label: 'Completed', tone: AppBadgeTone.success);
      case 'draft':
        return const AppBadge(label: 'Draft', tone: AppBadgeTone.draft);
      case 'locked':
        return const AppBadge(label: 'Locked', tone: AppBadgeTone.neutral);
      default:
        final words = status.replaceAll('_', ' ').trim();
        final text = words.isEmpty ? words : words[0].toUpperCase() + words.substring(1);
        return AppBadge(label: text, tone: AppBadgeTone.neutral, icon: icon);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final app = context.appColors;

    final (Color bg, Color fg, IconData defaultIcon) = switch (tone) {
      AppBadgeTone.success => (app.successContainer, app.onSuccessContainer, LucideIcons.checkCircle2),
      AppBadgeTone.warning => (app.warningContainer, app.onWarningContainer, LucideIcons.alertTriangle),
      AppBadgeTone.danger => (cs.errorContainer, cs.onErrorContainer, LucideIcons.alertCircle),
      AppBadgeTone.info => (cs.tertiaryContainer, cs.onTertiaryContainer, LucideIcons.info),
      AppBadgeTone.neutral || AppBadgeTone.draft =>
        (cs.surfaceContainerHigh, cs.onSurfaceVariant, LucideIcons.circleDot),
    };

    return Semantics(
      label: '$label status',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xxs + 1),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(pill ? 100 : AppRadius.sm),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon ?? defaultIcon, size: AppIconSize.sm, color: fg),
            const SizedBox(width: AppSpacing.xxs),
            Flexible(
              child: Text(
                label,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(color: fg),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Design-system name for [AppBadge].
typedef AppStatusBadge = AppBadge;
