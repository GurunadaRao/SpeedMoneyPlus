import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_theme.dart';

/// Personalized time-based greeting header with notification bell and drawer menu button.
class DashboardHeader extends StatelessWidget {
  const DashboardHeader({
    super.key,
    this.displayName = 'Applicant',
    this.unreadCount = 0,
    this.onDarkBackground = false,
    this.onNotificationsTap,
    this.onMenuTap,
  });

  final String displayName;
  final int unreadCount;
  final bool onDarkBackground;
  final VoidCallback? onNotificationsTap;
  final VoidCallback? onMenuTap;

  /// Returns a time-of-day greeting prefix.
  static String greeting(DateTime time) {
    if (time.hour < 12) return 'Good morning,';
    if (time.hour < 17) return 'Good afternoon,';
    return 'Good evening,';
  }

  void _openDrawerFallback(BuildContext context) {
    final scaffold = Scaffold.maybeOf(context);
    if (scaffold != null && scaffold.hasEndDrawer) {
      scaffold.openEndDrawer();
      return;
    }
    final rootScaffold = context.findRootAncestorStateOfType<ScaffoldState>();
    if (rootScaffold != null && rootScaffold.hasEndDrawer) {
      rootScaffold.openEndDrawer();
      return;
    }
    if (scaffold != null && scaffold.hasDrawer) {
      scaffold.openDrawer();
    } else {
      rootScaffold?.openDrawer();
    }
  }

  @override
  Widget build(BuildContext context) {
    final resolvedName = displayName.trim().isEmpty ? 'Applicant' : displayName.trim();
    final buttonBg = onDarkBackground
        ? Colors.white.withValues(alpha: 0.16)
        : AppColors.surface;
    final buttonBorder = onDarkBackground
        ? Colors.white.withValues(alpha: 0.25)
        : AppColors.border.withValues(alpha: 0.8);
    final iconColor = onDarkBackground ? Colors.white : AppColors.textPrimary;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  greeting(DateTime.now()),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppFont.style(
                    fontSize: 23,
                    fontWeight: FontWeight.w800,
                    color: onDarkBackground ? Colors.white : AppColors.textPrimary,
                    letterSpacing: -0.5,
                    height: 1.15,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  resolvedName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppFont.style(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: onDarkBackground
                        ? Colors.white.withValues(alpha: 0.92)
                        : AppColors.primary,
                    letterSpacing: -0.2,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Semantics(
            button: true,
            label: 'Notifications',
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: onNotificationsTap,
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: buttonBg,
                  shape: BoxShape.circle,
                  border: Border.all(color: buttonBorder),
                ),
                alignment: Alignment.center,
                child: Badge(
                  isLabelVisible: unreadCount > 0,
                  label: Text('$unreadCount'),
                  child: Icon(LucideIcons.bell, size: 19, color: iconColor),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Semantics(
            button: true,
            label: 'Open navigation menu',
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: onMenuTap ?? () => _openDrawerFallback(context),
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: buttonBg,
                  shape: BoxShape.circle,
                  border: Border.all(color: buttonBorder),
                ),
                alignment: Alignment.center,
                child: Icon(LucideIcons.menu, size: 19, color: iconColor),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
