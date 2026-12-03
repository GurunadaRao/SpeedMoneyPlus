import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/console/domain/console_models.dart';
import '../auth/admin_permissions.dart';
import '../router/app_routes.dart';
import 'feature_nav.dart';

/// Colour family of the count badge on a navigation item.
enum BadgeTone { warning, success, danger, info, neutral }

/// One destination in the navigation. Defined once and rendered by both the desktop sidebar and the mobile drawer,
/// so the two can never drift apart.
class NavEntry {
  const NavEntry({required this.icon, required this.label, required this.route, required this.isSelected, this.badge, this.tone = BadgeTone.neutral, this.permission});

  final IconData icon;
  final String label;
  final String route;
  final bool Function(String currentRoute) isSelected;
  final String? badge;
  final BadgeTone tone;

  /// The permission a role needs to see this entry (null = everyone). Hides links only; the server enforces access.
  final String? permission;
}

class NavSection {
  const NavSection(this.title, this.entries);
  final String title;
  final List<NavEntry> entries;
}

String? _count(int? n) => n == null ? null : '$n';

/// The console's navigation, mapped to the loan journey: review → approve → bank → sign → payout → repayment.
/// Badges come from the server's overview (null until it has loaded, so no badge shows a wrong zero).
List<NavSection> buildNav({AdminOverview? overview, int unreadNotifications = 0, String? role}) {
  final o = overview;
  // A queue is selected only on its own page; loan details live under /requests.
  NavEntry queue(IconData icon, String label, String route, String status, BadgeTone tone) =>
      NavEntry(icon: icon, label: label, route: route, isSelected: (r) => r == route, badge: _count(o?.count(status)), tone: tone);

  final core = [
    NavSection('Workspace', [
      NavEntry(icon: LucideIcons.layoutDashboard, label: 'Home Overview', route: AppRoutes.home, isSelected: (r) => r == AppRoutes.home),
      NavEntry(
        icon: LucideIcons.bell,
        label: 'Notifications',
        route: AppRoutes.notifications,
        isSelected: (r) => r == AppRoutes.notifications,
        badge: unreadNotifications > 0 ? '$unreadNotifications' : null,
        tone: BadgeTone.danger,
      ),
    ]),
    NavSection('Applications', [
      queue(LucideIcons.clock, 'Under Review', AppRoutes.underReview, 'UNDER_REVIEW', BadgeTone.warning),
      queue(LucideIcons.checkCircle2, 'Approved Loans', AppRoutes.approved, 'APPROVED', BadgeTone.info),
      queue(LucideIcons.playCircle, 'Active Loans', AppRoutes.active, 'ACTIVE', BadgeTone.success),
      queue(LucideIcons.archive, 'Closed Loans', AppRoutes.closed, 'CLOSED', BadgeTone.neutral),
      queue(LucideIcons.xCircle, 'Rejected Loans', AppRoutes.rejected, 'REJECTED', BadgeTone.danger),
      NavEntry(
        icon: LucideIcons.files,
        label: 'All Applications',
        route: AppRoutes.requests,
        isSelected: (r) => r == AppRoutes.requests || r.startsWith('${AppRoutes.requests}/'),
      ),
    ]),
    NavSection('Business', [
      NavEntry(icon: LucideIcons.store, label: 'Loan Products', route: AppRoutes.products, isSelected: (r) => r.startsWith(AppRoutes.products)),
      NavEntry(icon: LucideIcons.percent, label: 'Loan Charges', route: AppRoutes.charges, isSelected: (r) => r == AppRoutes.charges),
    ]),
  ];

  // Feature sections are appended; entries the role may not use (and sections left empty) are dropped.
  return [
    for (final section in [...core, ...featureNavSections])
      if (section.entries.any((e) => e.permission == null || roleCan(role, e.permission!)))
        NavSection(section.title, [for (final e in section.entries) if (e.permission == null || roleCan(role, e.permission!)) e]),
  ];
}

/// Heading shown in the app bar for a route.
String pageTitle(String route) {
  switch (route) {
    case AppRoutes.home:
      return 'Home Overview';
    case AppRoutes.notifications:
      return 'Notifications';
    case AppRoutes.underReview:
      return 'Under Review';
    case AppRoutes.approved:
      return 'Approved Loans';
    case AppRoutes.active:
      return 'Active Loans';
    case AppRoutes.closed:
      return 'Closed Loans';
    case AppRoutes.rejected:
      return 'Rejected Loans';
    case AppRoutes.requests:
      return 'All Applications';
    case AppRoutes.products:
      return 'Loan Products';
    case AppRoutes.productCreate:
      return 'Create Loan Product';
    case AppRoutes.charges:
      return 'Loan Charges';
  }
  final feature = featureTitles[route];
  if (feature != null) return feature;
  for (final d in featureDetails) {
    if (route.startsWith('${d.list}/')) return d.title;
  }
  if (route.startsWith('${AppRoutes.requests}/')) return 'Loan Application';
  if (route.startsWith('${AppRoutes.products}/') && route.endsWith('/edit')) return 'Edit Loan Product';
  return 'Admin Console';
}

/// Where "back" goes from [path] when there is nothing to pop: a detail page returns to its list, every list to the
/// home overview, and the home overview to nothing (the caller then asks for a second press before leaving).
String? adminBackTarget(String path) {
  if (path == AppRoutes.home) return null;
  if (path.startsWith('${AppRoutes.requests}/')) return AppRoutes.requests;
  for (final d in featureDetails) {
    if (path.startsWith('${d.list}/')) return d.list;
  }
  if (path == AppRoutes.productCreate || (path.startsWith('${AppRoutes.products}/') && path.endsWith('/edit'))) return AppRoutes.products;
  return AppRoutes.home;
}
