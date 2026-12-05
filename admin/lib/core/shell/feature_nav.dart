import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../auth/admin_permissions.dart';
import '../router/app_routes.dart';
import 'admin_nav.dart';

/// The ONE place a feature adds itself to the navigation. `buildNav` appends [featureNavSections] after the core
/// sections, hides entries whose `permission` the signed-in role lacks, and drops sections left empty.
/// To add a feature: add its entries here, its titles/details below, and its routes in `feature_routes.dart`.
final List<NavSection> featureNavSections = [
  NavSection('Insights', [
    NavEntry(
      icon: LucideIcons.chartColumn,
      label: 'Analytics',
      route: AppRoutes.analytics,
      isSelected: (r) => r == AppRoutes.analytics,
      permission: AdminPermission.reportsRead,
    ),
  ]),
  NavSection('Customers', [
    NavEntry(
      icon: LucideIcons.users,
      label: 'All Users',
      route: AppRoutes.customers,
      isSelected: (r) => r == AppRoutes.customers || r.startsWith('${AppRoutes.customers}/'),
      permission: AdminPermission.loansRead,
    ),
    NavEntry(
      icon: LucideIcons.userPen,
      label: 'Profile Edit Requests',
      route: AppRoutes.profileRequests,
      isSelected: (r) => r == AppRoutes.profileRequests,
      permission: AdminPermission.profileEditsReview,
    ),
  ]),
  NavSection('Agents', [
    NavEntry(
      icon: LucideIcons.userCog,
      label: 'Agents & Allocation',
      route: AppRoutes.agents,
      isSelected: (r) => r == AppRoutes.agents || (r.startsWith('${AppRoutes.agents}/') && r != AppRoutes.agentPerformance),
      permission: AdminPermission.loansRead,
    ),
    NavEntry(
      icon: LucideIcons.handCoins,
      label: 'Cash Handovers',
      route: AppRoutes.handovers,
      isSelected: (r) => r == AppRoutes.handovers,
      permission: AdminPermission.loansRead,
    ),
    NavEntry(
      icon: LucideIcons.target,
      label: 'Agent Performance',
      route: AppRoutes.agentPerformance,
      isSelected: (r) => r == AppRoutes.agentPerformance,
      permission: AdminPermission.loansRead,
    ),
  ]),
  NavSection('Content', [
    NavEntry(
      icon: LucideIcons.images,
      label: 'Home Banners',
      route: AppRoutes.banners,
      isSelected: (r) => r == AppRoutes.banners || r.startsWith('${AppRoutes.banners}/'),
      permission: AdminPermission.loansRead,
    ),
  ]),
  NavSection('Administration', [
    NavEntry(
      icon: LucideIcons.history,
      label: 'Audit Trail',
      route: AppRoutes.audit,
      isSelected: (r) => r == AppRoutes.audit,
      permission: AdminPermission.auditRead,
    ),
    NavEntry(
      icon: LucideIcons.settings,
      label: 'Settings',
      route: AppRoutes.config,
      isSelected: (r) => r == AppRoutes.config,
      permission: AdminPermission.configManage,
    ),
  ]),
];

/// App-bar headings for feature pages (exact route match).
const Map<String, String> featureTitles = {
  AppRoutes.grievances: 'Complaints',
  AppRoutes.dataRequests: 'Data Requests',
  AppRoutes.adjustments: 'Waivers & Write-offs',
  AppRoutes.paymentReviews: 'Payment Reviews',
  AppRoutes.watchlist: 'Watchlist',
  AppRoutes.chargebacks: 'Chargebacks',
  AppRoutes.accounting: 'Accounting',
  AppRoutes.config: 'Settings',
  AppRoutes.audit: 'Audit Trail',
  AppRoutes.security: 'Two-factor Sign-in',
  AppRoutes.staffSecurity: 'Staff Security',
  AppRoutes.agentPerformance: 'Agent Performance',
  AppRoutes.analytics: 'Analytics',
  AppRoutes.agents: 'Agents & Customer Allocation',
  AppRoutes.agentCreate: 'Create Field Agent',
  AppRoutes.handovers: 'Cash Handovers',
  AppRoutes.customers: 'User Master Ledger',
  AppRoutes.profileRequests: 'Profile Edit Requests',
  AppRoutes.banners: 'Home Banners',
  AppRoutes.bannerCreate: 'New Banner',
};

/// Detail pages that live under a list route: `<list>/<id>` shows [title] and goes back to the list.
const List<({String list, String title})> featureDetails = [
  (list: AppRoutes.grievances, title: 'Complaint'),
  (list: AppRoutes.banners, title: 'Edit Banner'),
  (list: AppRoutes.customers, title: 'Customer Profile Dossier'),
  (list: AppRoutes.agents, title: 'Agent Workspace'),
];
