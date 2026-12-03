import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';
import 'package:sm_customer/app/theme/app_colors.dart';
import 'package:sm_customer/app/theme/app_text_theme.dart';
import 'package:sm_customer/features/auth/domain/entities/user_entity.dart';
import 'package:sm_customer/features/notifications/presentation/viewmodels/notification_viewmodel.dart';

/// Reusable customer dashboard navbar/header layout:
/// - Personalized greeting & subtitle aligned to the left
/// - Notification bell with unread badge aligned to the right
/// - Navigation drawer hamburger button beside notifications (replaces profile avatar)
class DashboardHeader extends StatelessWidget {
  final UserEntity? user;
  final bool onDarkBackground;
  final VoidCallback? onMenuTap;

  const DashboardHeader({
    super.key,
    this.user,
    this.onDarkBackground = false,
    this.onMenuTap,
  });

  void _handleDrawerTap(BuildContext context) {
    if (onMenuTap != null) {
      onMenuTap!();
      return;
    }
    // Check closest scaffold first
    final scaffold = Scaffold.maybeOf(context);
    if (scaffold != null && scaffold.hasEndDrawer) {
      scaffold.openEndDrawer();
      return;
    }
    // Walk up to the root/portal shell scaffold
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

  String _timeGreeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning,';
    if (hour < 17) return 'Good afternoon,';
    return 'Good evening,';
  }

  String _userName() {
    final rawName = user?.displayName.trim();
    if (rawName != null && rawName.isNotEmpty && rawName != 'Applicant') {
      return rawName;
    }
    return 'Applicant';
  }

  @override
  Widget build(BuildContext context) {
    final notifVm = Provider.of<NotificationViewModel?>(context);
    final unreadCount = notifVm?.unreadCount ?? 0;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // 1. Personalized greeting in 2 lines: <greeting> (large font size) and <name>
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _timeGreeting(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppFont.style(
                    fontSize: 23.0,
                    fontWeight: FontWeight.w800,
                    color: onDarkBackground ? Colors.white : AppColors.textPrimary,
                    letterSpacing: -0.5,
                    height: 1.15,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  _userName(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppFont.style(
                    fontSize: 15.0,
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

          // 2. Notification icon with unread badge aligned to the right
          Semantics(
            button: true,
            label: 'Notifications',
            child: InkWell(
              onTap: () => context.push('/portal/notifications'),
              borderRadius: BorderRadius.circular(20),
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: onDarkBackground
                      ? Colors.white.withValues(alpha: 0.18)
                      : Colors.white,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: onDarkBackground
                        ? Colors.white.withValues(alpha: 0.35)
                        : const Color(0xFFE2E8F0),
                    width: 1.1,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.04),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Icon(
                      LucideIcons.bell,
                      size: 19,
                      color: onDarkBackground
                          ? Colors.white
                          : AppColors.primaryDark,
                    ),
                    if (unreadCount > 0)
                      Positioned(
                        top: 8,
                        right: 8,
                        child: Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: const Color(0xFFEF4444),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 1.5),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),

          const SizedBox(width: 10),

          // 3. Navigation Drawer Menu Button (replaces profile avatar)
          Semantics(
            button: true,
            label: 'Open navigation menu',
            child: InkWell(
              onTap: () => _handleDrawerTap(context),
              borderRadius: BorderRadius.circular(20),
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: onDarkBackground
                      ? Colors.white.withValues(alpha: 0.18)
                      : Colors.white,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: onDarkBackground
                        ? Colors.white.withValues(alpha: 0.35)
                        : const Color(0xFFE2E8F0),
                    width: 1.1,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.04),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Center(
                  child: Icon(
                    LucideIcons.menu,
                    size: 20,
                    color: onDarkBackground ? Colors.white : AppColors.primaryDark,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Type alias for DashboardHeader as customer dashboard navbar
typedef CustomerDashboardNavbar = DashboardHeader;

