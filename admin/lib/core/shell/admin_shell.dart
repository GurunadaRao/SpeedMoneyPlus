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
import '../theme/app_semantic_colors.dart';
import '../theme/app_tokens.dart';
import '../ui/app_empty_state.dart';
import '../widgets/brand_logo.dart';
import 'admin_nav.dart';

/// Width from which the console shows a sidebar instead of a drawer.
const double kDesktopBreakpoint = 900;
const Duration kRefreshEvery = Duration(seconds: 30);
const double _sidebarExpanded = 264;
const double _sidebarCollapsed = 76;

/// Fully rounded (pill) corners for the name chip and count badges.
const double _pill = 100;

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
        child: SingleChildScrollView(
          child: AppErrorState(title: 'Could not load your profile.', retryLabel: 'Retry', onRetry: () => ref.invalidate(adminProfileProvider)),
        ),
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
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final divider = Divider(height: 1, thickness: 1, color: cs.outlineVariant);
    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: cs.surface,
      appBar: AppBar(
        backgroundColor: cs.surfaceContainerLowest,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleSpacing: 0,
        iconTheme: IconThemeData(color: cs.onSurface),
        leading: isDetail
            ? IconButton(tooltip: 'Back', icon: const Icon(LucideIcons.arrowLeft, size: AppIconSize.md), onPressed: _onBack)
            : IconButton(tooltip: 'Open menu', icon: const Icon(LucideIcons.menu, size: AppIconSize.md), onPressed: () => _scaffoldKey.currentState?.openDrawer()),
        title: Row(children: [
          Semantics(
            button: true,
            label: 'Go to admin home',
            child: BrandLogo(size: 26, showWordmark: false, onTap: () => _go(AppRoutes.home)),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            ),
          ),
        ]),
        bottom: PreferredSize(preferredSize: const Size.fromHeight(1), child: divider),
      ),
      drawer: Drawer(
        backgroundColor: cs.surfaceContainerLowest,
        child: SafeArea(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.lg, AppSpacing.md, AppSpacing.md),
              child: Semantics(container: true, label: 'Signed in as $name, $role', child: _ProfileRow(name: name, role: role)),
            ),
            divider,
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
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
            divider,
            Padding(
              padding: const EdgeInsets.all(AppSpacing.sm),
              child: ListTile(
                minTileHeight: AppSizes.touch,
                shape: const RoundedRectangleBorder(borderRadius: AppRadius.mdAll),
                leading: Icon(LucideIcons.logOut, size: AppIconSize.md, color: cs.onSurfaceVariant),
                title: Text('Logout', style: theme.textTheme.labelLarge),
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
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final divider = Divider(height: 1, thickness: 1, color: cs.outlineVariant);
    final edge = BorderSide(color: cs.outlineVariant);
    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: cs.surface,
      body: SafeArea(
        child: Row(children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            width: width,
            decoration: BoxDecoration(color: cs.surfaceContainerLowest, border: Border(right: edge)),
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
                  divider,
                  Expanded(
                    child: ListView(
                      // Collapsed: (76 - 48) / 2 = 14 centres the 48 dp tiles.
                      padding: EdgeInsets.symmetric(horizontal: _collapsed ? 14 : AppSpacing.sm, vertical: AppSpacing.xs),
                      children: [
                        for (final section in sections) ...[
                          if (_collapsed) const SizedBox(height: AppSpacing.sm) else _SectionLabel(section.title),
                          for (final e in section.entries)
                            _NavTile(entry: e, selected: e.isSelected(widget.route), collapsed: _collapsed, onTap: () => _go(e.route)),
                        ],
                      ],
                    ),
                  ),
                  divider,
                  Padding(
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    child: _collapsed
                        ? Column(children: [
                            Tooltip(
                              message: name,
                              child: CircleAvatar(
                                radius: 18,
                                backgroundColor: cs.primary,
                                child: Icon(LucideIcons.shieldCheck, size: 18, color: cs.onPrimary),
                              ),
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            IconButton(
                              icon: Icon(LucideIcons.logOut, size: AppIconSize.md, color: cs.onSurfaceVariant),
                              tooltip: 'Logout',
                              onPressed: _signOut,
                            ),
                          ])
                        : Container(
                            padding: const EdgeInsets.fromLTRB(AppSpacing.sm, AppSpacing.xs, AppSpacing.xxs, AppSpacing.xs),
                            decoration: BoxDecoration(
                              color: cs.surfaceContainerLow,
                              borderRadius: AppRadius.cardAll,
                              border: Border.all(color: cs.outlineVariant),
                            ),
                            child: Row(children: [
                              Expanded(child: _ProfileRow(name: name, role: role, compact: true)),
                              IconButton(
                                icon: Icon(LucideIcons.logOut, size: AppIconSize.md, color: cs.onSurfaceVariant),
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
                height: AppSizes.appBar,
                padding: EdgeInsets.only(left: isDetail ? AppSpacing.sm : AppSpacing.lg, right: AppSpacing.lg),
                decoration: BoxDecoration(color: cs.surfaceContainerLowest, border: Border(bottom: edge)),
                child: Row(children: [
                  if (isDetail) ...[
                    IconButton(tooltip: 'Back', icon: Icon(LucideIcons.arrowLeft, size: AppIconSize.md, color: cs.onSurface), onPressed: _onBack),
                    const SizedBox(width: AppSpacing.xxs),
                  ],
                  Expanded(
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${AppConfig.appName} Admin',
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                      Semantics(
                        header: true,
                        child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                      ),
                    ]),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Container(
                    padding: const EdgeInsets.fromLTRB(6, 6, 14, 6),
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: BorderRadius.circular(_pill),
                      border: Border.all(color: cs.outlineVariant),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      CircleAvatar(radius: 13, backgroundColor: cs.primary, child: Icon(LucideIcons.user, size: 14, color: cs.onPrimary)),
                      const SizedBox(width: AppSpacing.xs),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 180),
                        child: Text(name,
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelMedium?.copyWith(color: cs.onPrimaryContainer)),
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
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return SizedBox(
      height: AppSizes.appBar,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: collapsed ? 0 : AppSpacing.md),
        child: collapsed
            ? Center(
                child: IconButton(
                  icon: Icon(LucideIcons.panelLeftOpen, size: AppIconSize.md, color: muted),
                  tooltip: 'Expand sidebar',
                  onPressed: onToggle,
                ),
              )
            : Row(children: [
                Expanded(child: Align(alignment: Alignment.centerLeft, child: BrandLogo(size: 28, onTap: onLogoTap))),
                IconButton(
                  icon: Icon(LucideIcons.panelLeftClose, size: AppIconSize.md, color: muted),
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
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Row(children: [
      CircleAvatar(
        radius: compact ? 18 : 22,
        backgroundColor: cs.primary,
        child: Icon(LucideIcons.shieldCheck, color: cs.onPrimary, size: compact ? 18 : 22),
      ),
      const SizedBox(width: AppSpacing.sm),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text(role, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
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
        padding: const EdgeInsets.fromLTRB(AppSpacing.sm, AppSpacing.md, AppSpacing.sm, 6),
        child: Text(title.toUpperCase(),
            style: Theme.of(context).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: 1.1, color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );
}

class _NavTile extends StatelessWidget {
  const _NavTile({required this.entry, required this.selected, required this.collapsed, required this.onTap});

  final NavEntry entry;
  final bool selected;
  final bool collapsed;
  final VoidCallback onTap;

  /// Tonal (background, text) pair for the count badge; solid when the tile is selected.
  (Color, Color) _badgeColors(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final app = context.appColors;
    if (selected) return (cs.primary, cs.onPrimary);
    return switch (entry.tone) {
      BadgeTone.warning => (app.warningContainer, app.onWarningContainer),
      BadgeTone.success => (app.successContainer, app.onSuccessContainer),
      BadgeTone.danger => (cs.errorContainer, cs.onErrorContainer),
      BadgeTone.info => (cs.tertiaryContainer, cs.onTertiaryContainer),
      BadgeTone.neutral => (cs.surfaceContainer, cs.onSurfaceVariant),
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final iconColor = selected ? cs.primary : cs.onSurfaceVariant;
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
              borderRadius: AppRadius.mdAll,
              child: Container(
                height: AppSizes.touch,
                width: AppSizes.touch,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: selected ? cs.primaryContainer : Colors.transparent, borderRadius: AppRadius.mdAll),
                child: Icon(entry.icon, color: iconColor, size: AppIconSize.md),
              ),
            ),
          ),
        ),
      );
    }

    final (badgeBg, badgeFg) = _badgeColors(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xxs),
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        excludeSemantics: true,
        onTap: onTap,
        child: Material(
          color: selected ? cs.primaryContainer : Colors.transparent,
          borderRadius: AppRadius.mdAll,
          child: InkWell(
            onTap: onTap,
            borderRadius: AppRadius.mdAll,
            hoverColor: cs.surfaceContainerLow,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: AppSizes.touch),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
                child: Row(children: [
                  Icon(entry.icon, color: iconColor, size: AppIconSize.md),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(entry.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                        )),
                  ),
                  if (badge != null)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs, vertical: 2),
                      decoration: BoxDecoration(color: badgeBg, borderRadius: BorderRadius.circular(_pill)),
                      child: Text(badge, style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700, color: badgeFg)),
                    ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
