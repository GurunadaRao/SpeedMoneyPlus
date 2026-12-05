import 'package:go_router/go_router.dart';

import '../../features/accounting/presentation/screens/accounting_screen.dart';
import '../../features/agent_performance/presentation/screens/agent_performance_screen.dart';
import '../../features/analytics/presentation/analytics_screen.dart';
import '../../features/agents/agents_screens.dart';
import '../../features/audit/presentation/screens/audit_screen.dart';
import '../../features/banners/domain/banner_models.dart';
import '../../features/customers/presentation/customers_screen.dart';
import '../../features/customers/presentation/profile_requests_screen.dart';
import '../../features/banners/presentation/banner_editor_screen.dart';
import '../../features/banners/presentation/banners_screen.dart';
import '../../features/config/presentation/screens/config_screen.dart';
import '../../features/finance_ops/presentation/screens/adjustments_screen.dart';
import '../../features/finance_ops/presentation/screens/payment_reviews_screen.dart';
import '../../features/risk/presentation/screens/risk_screens.dart';
import '../../features/security/presentation/screens/security_screens.dart';
import '../../features/service/presentation/screens/data_requests_screen.dart';
import '../../features/service/presentation/screens/grievance_detail_screen.dart';
import '../../features/service/presentation/screens/grievances_screen.dart';
import 'app_routes.dart';

/// The ONE place a feature adds its pages to the signed-in console. They render inside the navigation shell, so a page
/// returns its content only (no Scaffold). Pair each entry with a nav entry in `core/shell/feature_nav.dart`.
final List<RouteBase> featureRoutes = [
  GoRoute(path: AppRoutes.customers, builder: (context, state) => const CustomersScreen()),
  GoRoute(path: '${AppRoutes.customers}/:uid', builder: (context, state) => CustomerDossierScreen(uid: state.pathParameters['uid']!)),
  GoRoute(path: AppRoutes.profileRequests, builder: (context, state) => const ProfileRequestsScreen()),
  GoRoute(path: AppRoutes.banners, builder: (context, state) => const BannersScreen()),
  GoRoute(path: AppRoutes.bannerCreate, builder: (context, state) => const BannerEditorScreen()),
  // Opened from the list with the banner as `extra`; a reload (no extra) falls back to the list.
  GoRoute(
    path: '${AppRoutes.banners}/:id/edit',
    redirect: (context, state) => state.extra is HomeBanner ? null : AppRoutes.banners,
    builder: (context, state) => BannerEditorScreen(existing: state.extra! as HomeBanner),
  ),
  GoRoute(path: AppRoutes.grievances, builder: (context, state) => const GrievancesScreen()),
  GoRoute(path: '${AppRoutes.grievances}/:id', builder: (context, state) => GrievanceDetailScreen(grvId: state.pathParameters['id']!)),
  GoRoute(path: AppRoutes.dataRequests, builder: (context, state) => const DataRequestsScreen()),
  GoRoute(path: AppRoutes.adjustments, builder: (context, state) => const AdjustmentsScreen()),
  GoRoute(path: AppRoutes.paymentReviews, builder: (context, state) => const PaymentReviewsScreen()),
  GoRoute(path: AppRoutes.watchlist, builder: (context, state) => const WatchlistScreen()),
  GoRoute(path: AppRoutes.chargebacks, builder: (context, state) => const ChargebacksScreen()),
  GoRoute(path: AppRoutes.accounting, builder: (context, state) => const AccountingScreen()),
  GoRoute(path: AppRoutes.config, builder: (context, state) => const ConfigScreen()),
  GoRoute(path: AppRoutes.audit, builder: (context, state) => const AuditScreen()),
  GoRoute(path: AppRoutes.security, builder: (context, state) => const TwoFactorScreen()),
  GoRoute(path: AppRoutes.staffSecurity, builder: (context, state) => const StaffSecurityScreen()),
  GoRoute(path: AppRoutes.agentPerformance, builder: (context, state) => const AgentPerformanceScreen()),
  GoRoute(path: AppRoutes.analytics, builder: (context, state) => const AnalyticsScreen()),
  // After /agents/performance so "performance" is never read as an agent id; /create before /:id for the same reason.
  GoRoute(path: AppRoutes.agents, builder: (context, state) => const AgentsScreen()),
  GoRoute(path: AppRoutes.agentCreate, builder: (context, state) => const CreateAgentScreen()),
  GoRoute(path: '${AppRoutes.agents}/:id', builder: (context, state) => AgentWorkspaceScreen(agentId: state.pathParameters['id']!)),
  GoRoute(path: AppRoutes.handovers, builder: (context, state) => const HandoversScreen()),
];
