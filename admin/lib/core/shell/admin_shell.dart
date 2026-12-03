import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/auth/presentation/auth_providers.dart';
import '../../features/console/presentation/console_providers.dart';
import '../config/app_config.dart';
import '../router/app_routes.dart';
import '../theme/app_colors.dart';
import '../theme/app_text_theme.dart';
import '../widgets/brand_logo.dart';
import 'admin_nav.dart';

/// Width from which the console shows a sidebar instead of a drawer.
const double kDesktopBreakpoint = 900;
const Duration kRefreshEvery = Duration(seconds: 30);
const double _sidebarExpanded = 264;
const double _sidebarCollapsed = 76;
const _navy = AppColors.primaryDark;

/// Human label for an admin role, shown under the name.
String roleLabel(String? role) => switch (role) {
      'super_admin' => 'Super Admin',
      'admin' => 'Administrator',
      'underwriter' => 'Underwriter',
      'support' => 'Support',
      _ => 'Staff',
    };

/// The frame around every signed-in page (archive: AdminShell). Phones: app bar + drawer with the profile row on top and
/// Logout at the bottom. Wide screens: collapsible white sidebar (logo, sections, profile card with logout) and a top bar
/// with the console caption, page title and the signed-in name. Holds the page until the admin's profile has loaded.
class AdminShell extends ConsumerStatefulWidget {
  const AdminShell({super.key, required this.route, required this.child});

  /// Current location without query, used for the title, the selected item and the back target.
  final String route;
  final Widget child;

  @override
  ConsumerState<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends ConsumerState<AdminShell> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  Timer? _poll;
  bool _collapsed = false;
  DateTime? _lastBack;

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(kRefreshEvery, (_) => refreshConsole(ref));
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  void _go(String route) {
    if (route != widget.route) context.go(route);
  }

  void _signOut() => ref.read(adminSignOutProvider)();

  void _onBack() {
    final scaffold = _scaffoldKey.currentState;
    if (scaffold?.isDrawerOpen ?? false) {
      scaffold!.closeDrawer();
      return;
    }
    final target = adminBackTarget(widget.route);
    if (target != null) {
      context.go(target);
      return;
    }
    // On the home page: a second back press within two seconds leaves the app.
    final now = DateTime.now();
    if (_lastBack != null && now.difference(_lastBack!) < const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _lastBack = now;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Press back again to exit'), duration: Duration(seconds: 2)));
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(adminProfileProvider);
    final overview = ref.watch(overviewProvider).value;
    final unread = ref.watch(notificationsProvider).value?.unread ?? 0;
    final sections = buildNav(overview: overview, unreadNotifications: unread, role: profile.value?.role);
    final wide = MediaQuery.sizeOf(context).width >= kDesktopBreakpoint;
    final title = pageTitle(widget.route);
    final isDetail = adminBackTarget(widget.route) != AppRoutes.home && adminBackTarget(widget.route) != null;
    final name = profile.value?.name ?? 'Administrator';
    final role = roleLabel(profile.value?.role);

    final body = profile.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      // A rejected session signs out and the router leaves this screen; anything else (offline) can be retried.
      error: (_, _) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Could not load your profile.'),
          TextButton(onPressed: () => ref.invalidate(adminProfileProvider), child: const Text('Retry')),
        ]),
      ),
      data: (_) => widget.child,
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: wide
          ? _wideLayout(sections: sections, title: title, isDetail: isDetail, name: name, role: role, body: body)
          : _phoneLayout(sections: sections, title: title, isDetail: isDetail, name: name, role: role, body: body),
    );
  }

  Widget _phoneLayout({
    required List<NavSection> sections,
    required String title,
    required bool isDetail,
    required String name,
    required String role,
    required Widget body,
  }) {
    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleSpacing: 0,
        iconTheme: const IconThemeData(color: _navy),
        leading: isDetail
            ? IconButton(tooltip: 'Back', icon: const Icon(LucideIcons.arrowLeft, size: 20), onPressed: _onBack)
            : IconButton(tooltip: 'Open menu', icon: const Icon(LucideIcons.menu, size: 20), onPressed: () => _scaffoldKey.currentState?.openDrawer()),
        title: Row(children: [
          Semantics(
            button: true,
            label: 'Go to admin home',
            child: BrandLogo(size: 26, showWordmark: false, onTap: () => _go(AppRoutes.home)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(title,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: AppFont.style(fontSize: 16.5, fontWeight: FontWeight.w700, color: _navy)),
            ),
          ),
        ]),
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, thickness: 1, color: AppColors.border),
        ),
      ),
      drawer: Drawer(
        backgroundColor: AppColors.surface,
        child: SafeArea(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
              child: Semantics(container: true, label: 'Signed in as $name, $role', child: _ProfileRow(name: name, role: role)),
            ),
            const Divider(height: 1, color: AppColors.border),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                children: [
                  for (final section in sections) ...[
                    _SectionLabel(section.title),
                    for (final e in section.entries)
                      _NavTile(
                        entry: e,
                        selected: e.isSelected(widget.route),
                        collapsed: false,
                        onTap: () {
                          Navigator.of(context).pop(); // close the drawer first
                          _go(e.route);
                        },
                      ),
                  ],
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.border),
            Padding(
              padding: const EdgeInsets.all(10),
              child: ListTile(
                dense: true,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                leading: const Icon(LucideIcons.logOut, size: 19, color: AppColors.textSecondary),
                title: Text('Logout', style: AppFont.style(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
                onTap: () {
                  Navigator.of(context).pop();
                  _signOut();
                },
              ),
            ),
          ]),
        ),
      ),
      body: body,
    );
  }

  Widget _wideLayout({
    required List<NavSection> sections,
    required String title,
    required bool isDetail,
    required String name,
    required String role,
    required Widget body,
  }) {
    final width = _collapsed ? _sidebarCollapsed : _sidebarExpanded;
    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Row(children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            width: width,
            decoration: const BoxDecoration(color: AppColors.surface, border: Border(right: BorderSide(color: AppColors.border))),
            child: ClipRect(
              child: OverflowBox(
                alignment: Alignment.topLeft,
                minWidth: width,
                maxWidth: width,
                child: Column(children: [
                  _SidebarHeader(
                    collapsed: _collapsed,
                    onToggle: () => setState(() => _collapsed = !_collapsed),
                    onLogoTap: () => _go(AppRoutes.home),
                  ),
                  const Divider(height: 1, color: AppColors.border),
                  Expanded(
                    child: ListView(
                      padding: EdgeInsets.fromLTRB(_collapsed ? 14 : 12, 8, _collapsed ? 14 : 12, 8),
                      children: [
                        for (final section in sections) ...[
                          if (_collapsed) const SizedBox(height: 10) else _SectionLabel(section.title),
                          for (final e in section.entries)
                            _NavTile(entry: e, selected: e.isSelected(widget.route), collapsed: _collapsed, onTap: () => _go(e.route)),
                        ],
                      ],
                    ),
                  ),
                  const Divider(height: 1, color: AppColors.border),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: _collapsed
                        ? Column(children: [
                            Tooltip(
                              message: name,
                              child: const CircleAvatar(
                                radius: 18,
                                backgroundColor: AppColors.primary,
                                child: Icon(LucideIcons.shieldCheck, size: 18, color: Colors.white),
                              ),
                            ),
                            const SizedBox(height: 8),
                            IconButton(
                              icon: const Icon(LucideIcons.logOut, size: 18, color: AppColors.textSecondary),
                              tooltip: 'Logout',
                              onPressed: _signOut,
                            ),
                          ])
                        : Container(
                            padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
                            decoration: BoxDecoration(
                              color: AppColors.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(AppColors.radiusM),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Row(children: [
                              Expanded(child: _ProfileRow(name: name, role: role, compact: true)),
                              IconButton(
                                icon: const Icon(LucideIcons.logOut, size: 18, color: AppColors.textSecondary),
                                tooltip: 'Logout',
                                onPressed: _signOut,
                              ),
                            ]),
                          ),
                  ),
                ]),
              ),
            ),
          ),
          Expanded(
            child: Column(children: [
              Container(
                height: 64,
                padding: EdgeInsets.only(left: isDetail ? 12 : 28, right: 28),
                decoration: const BoxDecoration(color: AppColors.surface, border: Border(bottom: BorderSide(color: AppColors.border))),
                child: Row(children: [
                  if (isDetail) ...[
                    IconButton(tooltip: 'Back', icon: const Icon(LucideIcons.arrowLeft, size: 20, color: AppColors.primaryDark), onPressed: _onBack),
                    const SizedBox(width: 4),
                  ],
                  Expanded(
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${AppConfig.appName} Admin',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppFont.style(fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.3, color: AppColors.textMuted)),
                      const SizedBox(height: 2),
                      Semantics(
                        header: true,
                        child: Text(title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppFont.style(fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: -0.2, color: AppColors.primaryDark)),
                      ),
                    ]),
                  ),
                  const SizedBox(width: 16),
                  Container(
                    padding: const EdgeInsets.fromLTRB(6, 6, 14, 6),
                    decoration: BoxDecoration(
                      color: AppColors.primarySubtle,
                      borderRadius: BorderRadius.circular(AppColors.radiusPill),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const CircleAvatar(radius: 13, backgroundColor: AppColors.primary, child: Icon(LucideIcons.user, size: 14, color: Colors.white)),
                      const SizedBox(width: 8),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 180),
                        child: Text(name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppFont.style(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
                      ),
                    ]),
                  ),
                ]),
              ),
              Expanded(child: body),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Brand row at the top of the sidebar with the collapse toggle.
class _SidebarHeader extends StatelessWidget {
  const _SidebarHeader({required this.collapsed, required this.onToggle, required this.onLogoTap});

  final bool collapsed;
  final VoidCallback onToggle;
  final VoidCallback onLogoTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 64,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: collapsed ? 0 : 16),
        child: collapsed
            ? Center(
                child: IconButton(
                  icon: const Icon(LucideIcons.panelLeftOpen, size: 20, color: AppColors.textSecondary),
                  tooltip: 'Expand sidebar',
                  onPressed: onToggle,
                ),
              )
            : Row(children: [
                Expanded(child: Align(alignment: Alignment.centerLeft, child: BrandLogo(size: 28, onTap: onLogoTap))),
                IconButton(
                  icon: const Icon(LucideIcons.panelLeftClose, size: 20, color: AppColors.textSecondary),
                  tooltip: 'Collapse sidebar',
                  onPressed: onToggle,
                ),
              ]),
      ),
    );
  }
}

/// Avatar + name + role, used in the drawer header and the sidebar footer.
class _ProfileRow extends StatelessWidget {
  const _ProfileRow({required this.name, required this.role, this.compact = false});

  final String name;
  final String role;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      CircleAvatar(
        radius: compact ? 18 : 22,
        backgroundColor: AppColors.primary,
        child: Icon(LucideIcons.shieldCheck, color: Colors.white, size: compact ? 18 : 22),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppFont.style(fontSize: compact ? 12.5 : 14, fontWeight: FontWeight.w800, color: AppColors.primaryDark)),
          const SizedBox(height: 2),
          Text(role, style: AppFont.style(fontSize: 11, color: AppColors.textSecondary)),
        ]),
      ),
    ]);
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 6),
        child: Text(title.toUpperCase(),
            style: AppFont.style(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.1, color: AppColors.textMuted)),
      );
}

class _NavTile extends StatelessWidget {
  const _NavTile({required this.entry, required this.selected, required this.collapsed, required this.onTap});

  final NavEntry entry;
  final bool selected;
  final bool collapsed;
  final VoidCallback onTap;

  /// Tonal (background, text) pair for the count badge; solid when the tile is selected.
  (Color, Color) _badgeColors() {
    if (selected) return (AppColors.primary, Colors.white);
    return switch (entry.tone) {
      BadgeTone.warning => (AppColors.warningContainer, AppColors.warningText),
      BadgeTone.success => (AppColors.secondaryContainer, AppColors.onSecondaryContainer),
      BadgeTone.danger => (AppColors.dangerContainer, AppColors.dangerText),
      BadgeTone.info => (AppColors.infoContainer, AppColors.infoText),
      BadgeTone.neutral => (AppColors.surfaceContainer, AppColors.textSecondary),
    };
  }

  @override
  Widget build(BuildContext context) {
    final iconColor = selected ? AppColors.primary : AppColors.textSecondary;
    final badge = entry.badge;
    final label = badge == null ? entry.label : '${entry.label}, $badge items';

    if (collapsed) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Tooltip(
          message: badge == null ? entry.label : '${entry.label} ($badge)',
          child: Semantics(
            button: true,
            selected: selected,
            label: label,
            excludeSemantics: true,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                height: 48,
                width: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: selected ? AppColors.primaryContainer : Colors.transparent, borderRadius: BorderRadius.circular(12)),
                child: Icon(entry.icon, color: iconColor, size: 20),
              ),
            ),
          ),
        ),
      );
    }

    final (badgeBg, badgeFg) = _badgeColors();
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        excludeSemantics: true,
        onTap: onTap,
        child: Material(
          color: selected ? AppColors.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            hoverColor: AppColors.surfaceContainerLow,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              child: Row(children: [
                Icon(entry.icon, color: iconColor, size: 19),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(entry.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppFont.style(
                        fontSize: 13.5,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                        color: selected ? AppColors.primaryDark : AppColors.textSecondary,
                      )),
                ),
                if (badge != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(color: badgeBg, borderRadius: BorderRadius.circular(AppColors.radiusPill)),
                    child: Text(badge, style: AppFont.style(fontSize: 11.5, fontWeight: FontWeight.w700, color: badgeFg)),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
