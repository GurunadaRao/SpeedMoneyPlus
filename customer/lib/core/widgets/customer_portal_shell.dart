import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/home/presentation/providers/home_state.dart';
import '../../features/profile/data/profile_repository.dart';
import '../../features/security/presentation/biometric_provider.dart';
import '../router/app_router.dart';
import '../state/app_state.dart';
import '../theme/app_colors.dart';
import '../theme/app_text_theme.dart';
import 'brand_logo.dart';

/// Responsive portal shell replacing the bottom navigation bar.
///
/// - Mobile / Tablet (`< 900px`): uses `endDrawer` opened by `DashboardHeader` or top app bar.
/// - Desktop (`>= 900px`): uses a collapsible left navigation sidebar.
class CustomerPortalShell extends ConsumerStatefulWidget {
  const CustomerPortalShell({
    super.key,
    required this.child,
    required this.currentRoute,
  });

  final Widget child;
  final String currentRoute;

  @override
  ConsumerState<CustomerPortalShell> createState() => _CustomerPortalShellState();
}

class _CustomerPortalShellState extends ConsumerState<CustomerPortalShell> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  bool _isCollapsed = false;
  bool _isLoansMenuOpen = true;
  bool _isAboutMenuOpen = false;

  bool get _hidesHeader => widget.currentRoute.startsWith(AppRoutes.dashboard);

  bool _isSelected(String route) {
    if (route == AppRoutes.loans) return widget.currentRoute.startsWith(AppRoutes.loans);
    return widget.currentRoute == route || widget.currentRoute.startsWith('$route/');
  }

  bool _isAboutSelected() =>
      widget.currentRoute == AppRoutes.about ||
      widget.currentRoute == AppRoutes.privacy ||
      widget.currentRoute == AppRoutes.terms ||
      widget.currentRoute == AppRoutes.fairPracticesCode ||
      widget.currentRoute == AppRoutes.rbiDisclosures;

  Future<void> _handleSignOut() async {
    final cs = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: cs.errorContainer,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(LucideIcons.logOut, color: cs.error, size: 20),
            ),
            const SizedBox(width: 12),
            Text(
              'Sign Out',
              style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
          ],
        ),
        content: Text(
          'Are you sure you want to sign out of your SpeedMoney account?',
          style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: cs.error,
              foregroundColor: cs.onError,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            ),
            child: const Text('Sign Out'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      if (_scaffoldKey.currentState?.isEndDrawerOpen ?? false) {
        _scaffoldKey.currentState?.closeEndDrawer();
      }
      await ref.read(appSessionProvider.notifier).signOut();
    }
  }

  void _navigate(String route, {bool push = false}) {
    if (_scaffoldKey.currentState?.isEndDrawerOpen ?? false) {
      _scaffoldKey.currentState?.closeEndDrawer();
    }
    if (push) {
      context.push(route);
    } else {
      context.go(route);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(profileProvider).asData?.value;
    final homeState = ref.watch(homeDashboardProvider);
    final lockEnabled = ref.watch(biometricProvider.select((b) => b.enabled));

    final rawName = profile?.displayName.trim() ?? homeState.displayName.trim();
    final fullName = (rawName.isNotEmpty && rawName != 'Applicant')
        ? rawName
        : (profile?.phone?.isNotEmpty == true ? profile!.phone! : 'Applicant');
    final phone = profile?.phone;
    final photoUrl = profile?.photoUrl;
    final activeLoan = homeState.activeLoan;
    final activeCount = activeLoan != null ? 1 : 0;

    final isDesktop = MediaQuery.sizeOf(context).width >= 900;

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: AppColors.background,
      resizeToAvoidBottomInset: false,
      endDrawer: isDesktop
          ? null
          : _PortalDrawer(
              fullName: fullName,
              phone: phone,
              photoUrl: photoUrl,
              activeLoan: activeLoan,
              activeCount: activeCount,
              lockEnabled: lockEnabled,
              isLoansMenuOpen: _isLoansMenuOpen,
              isAboutMenuOpen: _isAboutMenuOpen,
              isSelected: _isSelected,
              isAboutSelected: _isAboutSelected(),
              currentRoute: widget.currentRoute,
              onToggleLoans: () => setState(() => _isLoansMenuOpen = !_isLoansMenuOpen),
              onToggleAbout: () => setState(() => _isAboutMenuOpen = !_isAboutMenuOpen),
              onNavigate: _navigate,
              onLockApp: () {
                _scaffoldKey.currentState?.closeEndDrawer();
                ref.read(appSessionProvider.notifier).lockSession();
              },
              onSignOut: _handleSignOut,
            ),
      body: SafeArea(
        bottom: false,
        child: isDesktop
            ? Row(
                children: [
                  _DesktopSidebar(
                    isCollapsed: _isCollapsed,
                    onToggleCollapse: () => setState(() => _isCollapsed = !_isCollapsed),
                    fullName: fullName,
                    phone: phone,
                    photoUrl: photoUrl,
                    activeLoan: activeLoan,
                    activeCount: activeCount,
                    isLoansMenuOpen: _isLoansMenuOpen,
                    isAboutMenuOpen: _isAboutMenuOpen,
                    isSelected: _isSelected,
                    isAboutSelected: _isAboutSelected(),
                    currentRoute: widget.currentRoute,
                    onToggleLoans: () => setState(() => _isLoansMenuOpen = !_isLoansMenuOpen),
                    onToggleAbout: () => setState(() => _isAboutMenuOpen = !_isAboutMenuOpen),
                    onNavigate: _navigate,
                    onSignOut: _handleSignOut,
                  ),
                  Expanded(
                    child: Column(
                      children: [
                        if (!_hidesHeader)
                          _TopHeaderBar(
                            lockEnabled: lockEnabled,
                            onLockApp: () => ref.read(appSessionProvider.notifier).lockSession(),
                            onProfileTap: () => _navigate(AppRoutes.profile),
                          ),
                        Expanded(child: widget.child),
                      ],
                    ),
                  ),
                ],
              )
            : Column(
                children: [
                  if (!_hidesHeader)
                    _TopHeaderBar(
                      showMenuButton: true,
                      lockEnabled: lockEnabled,
                      onMenuTap: () => _scaffoldKey.currentState?.openEndDrawer(),
                      onLockApp: () => ref.read(appSessionProvider.notifier).lockSession(),
                      onProfileTap: () => _navigate(AppRoutes.profile),
                    ),
                  Expanded(child: widget.child),
                ],
              ),
      ),
    );
  }
}

class _TopHeaderBar extends StatelessWidget {
  const _TopHeaderBar({
    this.showMenuButton = false,
    required this.lockEnabled,
    this.onMenuTap,
    required this.onLockApp,
    required this.onProfileTap,
  });

  final bool showMenuButton;
  final bool lockEnabled;
  final VoidCallback? onMenuTap;
  final VoidCallback onLockApp;
  final VoidCallback onProfileTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          if (showMenuButton) const BrandLogo(size: 28),
          const Spacer(),
          if (lockEnabled)
            IconButton(
              tooltip: 'Lock App',
              icon: const Icon(LucideIcons.lock, size: 20, color: AppColors.textSecondary),
              onPressed: onLockApp,
            ),
          IconButton(
            tooltip: 'My Profile',
            icon: const Icon(LucideIcons.user, size: 20, color: AppColors.textSecondary),
            onPressed: onProfileTap,
          ),
          if (showMenuButton)
            IconButton(
              tooltip: 'Open navigation menu',
              icon: const Icon(LucideIcons.menu, size: 22, color: AppColors.textPrimary),
              onPressed: onMenuTap,
            ),
        ],
      ),
    );
  }
}

class _PortalDrawer extends StatelessWidget {
  const _PortalDrawer({
    required this.fullName,
    required this.phone,
    required this.photoUrl,
    required this.activeLoan,
    required this.activeCount,
    required this.lockEnabled,
    required this.isLoansMenuOpen,
    required this.isAboutMenuOpen,
    required this.isSelected,
    required this.isAboutSelected,
    required this.currentRoute,
    required this.onToggleLoans,
    required this.onToggleAbout,
    required this.onNavigate,
    required this.onLockApp,
    required this.onSignOut,
  });

  final String fullName;
  final String? phone;
  final String? photoUrl;
  final ActiveLoanSummary? activeLoan;
  final int activeCount;
  final bool lockEnabled;
  final bool isLoansMenuOpen;
  final bool isAboutMenuOpen;
  final bool Function(String route) isSelected;
  final bool isAboutSelected;
  final String currentRoute;
  final VoidCallback onToggleLoans;
  final VoidCallback onToggleAbout;
  final void Function(String route, {bool push}) onNavigate;
  final VoidCallback onLockApp;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Drawer(
      backgroundColor: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(left: Radius.circular(20)),
      ),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 16),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () => onNavigate(AppRoutes.dashboard),
                    child: const BrandLogo(size: 32),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(LucideIcons.x, size: 20, color: AppColors.textSecondary),
                    tooltip: 'Close menu',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(16),
              child: InkWell(
                onTap: () => onNavigate(AppRoutes.profile),
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.border.withValues(alpha: 0.7)),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 20,
                        backgroundColor: cs.primary,
                        backgroundImage: (photoUrl != null && photoUrl!.isNotEmpty)
                            ? NetworkImage(photoUrl!)
                            : null,
                        child: (photoUrl == null || photoUrl!.isEmpty)
                            ? const Icon(LucideIcons.user, color: Colors.white, size: 18)
                            : null,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              fullName,
                              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textPrimary,
                                  ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              (phone != null && phone!.isNotEmpty) ? phone! : 'Verified Customer',
                              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                    color: AppColors.textSecondary,
                                  ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(LucideIcons.chevronRight, size: 16, color: AppColors.textSecondary),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: _NavList(
                isCollapsed: false,
                activeLoan: activeLoan,
                activeCount: activeCount,
                isLoansMenuOpen: isLoansMenuOpen,
                isAboutMenuOpen: isAboutMenuOpen,
                isSelected: isSelected,
                isAboutSelected: isAboutSelected,
                currentRoute: currentRoute,
                onToggleLoans: onToggleLoans,
                onToggleAbout: onToggleAbout,
                onNavigate: onNavigate,
                extraBottomItems: [
                  if (lockEnabled)
                    _SidebarItem(
                      icon: LucideIcons.lock,
                      label: 'Lock App',
                      isSelected: false,
                      isCollapsed: false,
                      onTap: onLockApp,
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(16),
              child: InkWell(
                onTap: onSignOut,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Row(
                    children: [
                      const Icon(LucideIcons.logOut, size: 20, color: AppColors.danger),
                      const SizedBox(width: 12),
                      Text(
                        'Sign Out',
                        style: AppFont.style(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppColors.danger,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DesktopSidebar extends StatelessWidget {
  const _DesktopSidebar({
    required this.isCollapsed,
    required this.onToggleCollapse,
    required this.fullName,
    required this.phone,
    required this.photoUrl,
    required this.activeLoan,
    required this.activeCount,
    required this.isLoansMenuOpen,
    required this.isAboutMenuOpen,
    required this.isSelected,
    required this.isAboutSelected,
    required this.currentRoute,
    required this.onToggleLoans,
    required this.onToggleAbout,
    required this.onNavigate,
    required this.onSignOut,
  });

  final bool isCollapsed;
  final VoidCallback onToggleCollapse;
  final String fullName;
  final String? phone;
  final String? photoUrl;
  final ActiveLoanSummary? activeLoan;
  final int activeCount;
  final bool isLoansMenuOpen;
  final bool isAboutMenuOpen;
  final bool Function(String route) isSelected;
  final bool isAboutSelected;
  final String currentRoute;
  final VoidCallback onToggleLoans;
  final VoidCallback onToggleAbout;
  final void Function(String route, {bool push}) onNavigate;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeInOut,
      width: isCollapsed ? 76 : 268,
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(right: BorderSide(color: AppColors.border)),
      ),
      child: Column(
        crossAxisAlignment: isCollapsed ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            child: Row(
              mainAxisAlignment: isCollapsed ? MainAxisAlignment.center : MainAxisAlignment.spaceBetween,
              children: [
                if (!isCollapsed)
                  GestureDetector(
                    onTap: () => onNavigate(AppRoutes.dashboard),
                    child: const BrandLogo(size: 30),
                  ),
                IconButton(
                  tooltip: isCollapsed ? 'Expand sidebar' : 'Collapse sidebar',
                  icon: Icon(
                    isCollapsed ? LucideIcons.panelLeftOpen : LucideIcons.panelLeftClose,
                    size: 18,
                    color: AppColors.textSecondary,
                  ),
                  onPressed: onToggleCollapse,
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _NavList(
              isCollapsed: isCollapsed,
              activeLoan: activeLoan,
              activeCount: activeCount,
              isLoansMenuOpen: isLoansMenuOpen,
              isAboutMenuOpen: isAboutMenuOpen,
              isSelected: isSelected,
              isAboutSelected: isAboutSelected,
              currentRoute: currentRoute,
              onToggleLoans: onToggleLoans,
              onToggleAbout: onToggleAbout,
              onNavigate: onNavigate,
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(12),
            child: _SidebarItem(
              icon: LucideIcons.logOut,
              label: 'Sign Out',
              isSelected: false,
              isCollapsed: isCollapsed,
              color: AppColors.danger,
              onTap: onSignOut,
            ),
          ),
        ],
      ),
    );
  }
}

class _NavList extends StatelessWidget {
  const _NavList({
    required this.isCollapsed,
    required this.activeLoan,
    required this.activeCount,
    required this.isLoansMenuOpen,
    required this.isAboutMenuOpen,
    required this.isSelected,
    required this.isAboutSelected,
    required this.currentRoute,
    required this.onToggleLoans,
    required this.onToggleAbout,
    required this.onNavigate,
    this.extraBottomItems = const [],
  });

  final bool isCollapsed;
  final ActiveLoanSummary? activeLoan;
  final int activeCount;
  final bool isLoansMenuOpen;
  final bool isAboutMenuOpen;
  final bool Function(String route) isSelected;
  final bool isAboutSelected;
  final String currentRoute;
  final VoidCallback onToggleLoans;
  final VoidCallback onToggleAbout;
  final void Function(String route, {bool push}) onNavigate;
  final List<Widget> extraBottomItems;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: EdgeInsets.symmetric(horizontal: isCollapsed ? 10 : 12, vertical: 8),
      children: [
        _SidebarItem(
          icon: LucideIcons.layoutDashboard,
          label: 'Dashboard',
          isSelected: isSelected(AppRoutes.dashboard),
          isCollapsed: isCollapsed,
          onTap: () => onNavigate(AppRoutes.dashboard),
        ),
        if (activeLoan != null)
          _SidebarItem(
            icon: LucideIcons.fileText,
            label: 'Loan Details',
            isSelected: false,
            isCollapsed: isCollapsed,
            onTap: () => onNavigate(AppRoutes.loans),
          ),
        _SidebarItem(
          icon: LucideIcons.walletCards,
          label: 'EMI & Payments',
          isSelected: isSelected(AppRoutes.repayments),
          isCollapsed: isCollapsed,
          onTap: () => onNavigate(AppRoutes.repayments),
        ),
        _SidebarItem(
          icon: LucideIcons.store,
          label: 'Loan Products',
          isSelected: isSelected(AppRoutes.products),
          isCollapsed: isCollapsed,
          onTap: () => onNavigate(AppRoutes.products),
        ),
        if (isCollapsed)
          _SidebarItem(
            icon: LucideIcons.files,
            label: 'My Loans & Applications',
            isSelected: isSelected(AppRoutes.loans),
            isCollapsed: true,
            onTap: () => onNavigate(AppRoutes.loans),
          )
        else ...[
          _ExpandableSidebarItem(
            icon: LucideIcons.files,
            label: 'My Loans & Applications',
            isSelected: isSelected(AppRoutes.loans),
            isExpanded: isLoansMenuOpen,
            totalCount: activeCount,
            onToggle: onToggleLoans,
          ),
          _AnimatedSubMenu(
            isExpanded: isLoansMenuOpen,
            children: [
              _SubMenuItem(
                icon: LucideIcons.layers,
                label: 'All Applications',
                isSelected: currentRoute == AppRoutes.loans,
                count: activeCount,
                onTap: () => onNavigate(AppRoutes.loans),
              ),
              _SubMenuItem(
                icon: LucideIcons.circleDot,
                label: 'Active Loans',
                isSelected: currentRoute == '${AppRoutes.loans}?filter=active',
                count: activeCount,
                dotColor: AppColors.secondary,
                onTap: () => onNavigate('${AppRoutes.loans}?filter=active'),
              ),
              _SubMenuItem(
                icon: LucideIcons.history,
                label: 'Past / Closed',
                isSelected: currentRoute == '${AppRoutes.loans}?filter=past',
                onTap: () => onNavigate('${AppRoutes.loans}?filter=past'),
              ),
              const SizedBox(height: 4),
            ],
          ),
        ],
        _SidebarItem(
          icon: LucideIcons.userCheck,
          label: 'My Profile',
          isSelected: isSelected(AppRoutes.profile),
          isCollapsed: isCollapsed,
          onTap: () => onNavigate(AppRoutes.profile),
        ),
        const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Divider(height: 1)),
        if (isCollapsed)
          _SidebarItem(
            icon: LucideIcons.info,
            label: 'About SpeedMoney',
            isSelected: isAboutSelected,
            isCollapsed: true,
            onTap: () => onNavigate(AppRoutes.about, push: true),
          )
        else ...[
          _ExpandableSidebarItem(
            icon: LucideIcons.info,
            label: 'About SpeedMoney',
            isSelected: isAboutSelected,
            isExpanded: isAboutMenuOpen,
            totalCount: 0,
            onToggle: onToggleAbout,
          ),
          _AnimatedSubMenu(
            isExpanded: isAboutMenuOpen,
            children: [
              _SubMenuItem(
                icon: LucideIcons.smartphone,
                label: 'About App',
                isSelected: currentRoute == AppRoutes.about,
                onTap: () => onNavigate(AppRoutes.about, push: true),
              ),
              _SubMenuItem(
                icon: LucideIcons.shieldCheck,
                label: 'Privacy Policy',
                isSelected: currentRoute == AppRoutes.privacy,
                onTap: () => onNavigate(AppRoutes.privacy, push: true),
              ),
              _SubMenuItem(
                icon: LucideIcons.fileText,
                label: 'Terms & Conditions',
                isSelected: currentRoute == AppRoutes.terms,
                onTap: () => onNavigate(AppRoutes.terms, push: true),
              ),
              _SubMenuItem(
                icon: LucideIcons.scale,
                label: 'Fair Practices Code',
                isSelected: currentRoute == AppRoutes.fairPracticesCode,
                onTap: () => onNavigate(AppRoutes.fairPracticesCode, push: true),
              ),
              _SubMenuItem(
                icon: LucideIcons.landmark,
                label: 'Statutory Disclosures',
                isSelected: currentRoute == AppRoutes.rbiDisclosures,
                onTap: () => onNavigate(AppRoutes.rbiDisclosures, push: true),
              ),
              const SizedBox(height: 4),
            ],
          ),
        ],
        ...extraBottomItems,
      ],
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.icon,
    required this.label,
    required this.isSelected,
    required this.isCollapsed,
    required this.onTap,
    this.color,
  });

  final IconData icon;
  final String label;
  final bool isSelected;
  final bool isCollapsed;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final fg = color ?? (isSelected ? AppColors.primary : AppColors.textSecondary);
    if (isCollapsed) {
      return Container(
        margin: const EdgeInsets.only(bottom: 6),
        child: Tooltip(
          message: label,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              height: 48,
              width: 48,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isSelected ? AppColors.primaryContainer : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: fg, size: 20),
            ),
          ),
        ),
      );
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: ListTile(
          dense: true,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          selected: isSelected,
          selectedTileColor: AppColors.primaryContainer,
          leading: Icon(icon, color: fg, size: 19),
          title: Text(
            label,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: color ?? (isSelected ? AppColors.primary : AppColors.textPrimary),
                  fontSize: 13,
                ),
          ),
          onTap: onTap,
        ),
      ),
    );
  }
}

class _ExpandableSidebarItem extends StatelessWidget {
  const _ExpandableSidebarItem({
    required this.icon,
    required this.label,
    required this.isSelected,
    required this.isExpanded,
    required this.totalCount,
    required this.onToggle,
  });

  final IconData icon;
  final String label;
  final bool isSelected;
  final bool isExpanded;
  final int totalCount;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: ListTile(
          dense: true,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          selected: isSelected,
          selectedTileColor: AppColors.primaryContainer,
          leading: Icon(
            icon,
            color: isSelected ? AppColors.primary : AppColors.textSecondary,
            size: 19,
          ),
          title: Text(
            label,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected ? AppColors.primary : AppColors.textPrimary,
                  fontSize: 13,
                ),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (totalCount > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  margin: const EdgeInsets.only(right: 4),
                  decoration: BoxDecoration(
                    color: isSelected ? AppColors.primary : AppColors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    totalCount.toString(),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: isSelected ? Colors.white : AppColors.textMuted,
                    ),
                  ),
                ),
              AnimatedRotation(
                turns: isExpanded ? 0.25 : 0.0,
                duration: const Duration(milliseconds: 150),
                child: Icon(
                  LucideIcons.chevronRight,
                  size: 15,
                  color: isSelected ? AppColors.primary : AppColors.textSecondary,
                ),
              ),
            ],
          ),
          onTap: onToggle,
        ),
      ),
    );
  }
}

class _AnimatedSubMenu extends StatelessWidget {
  const _AnimatedSubMenu({required this.isExpanded, required this.children});

  final bool isExpanded;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: AnimatedCrossFade(
        firstChild: Column(mainAxisSize: MainAxisSize.min, children: children),
        secondChild: const SizedBox(width: double.infinity, height: 0),
        crossFadeState: isExpanded ? CrossFadeState.showFirst : CrossFadeState.showSecond,
        duration: const Duration(milliseconds: 220),
        sizeCurve: Curves.easeInOutCubic,
      ),
    );
  }
}

class _SubMenuItem extends StatelessWidget {
  const _SubMenuItem({
    required this.icon,
    required this.label,
    required this.isSelected,
    this.count,
    this.dotColor,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool isSelected;
  final int? count;
  final Color? dotColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(left: 20, bottom: 3, right: 6),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: isSelected ? AppColors.primaryContainer : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
              border: isSelected ? Border.all(color: AppColors.primary.withValues(alpha: 0.2)) : null,
            ),
            child: Row(
              children: [
                if (dotColor != null && !isSelected) ...[
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 8),
                ] else ...[
                  Icon(
                    icon,
                    size: 14,
                    color: isSelected ? AppColors.primary : AppColors.textSecondary,
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                      color: isSelected ? AppColors.primary : AppColors.textPrimary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (count != null && count! > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: isSelected ? AppColors.primary : AppColors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      count.toString(),
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: isSelected ? Colors.white : AppColors.textMuted,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
