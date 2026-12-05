import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/auth/presentation/screens/login_screen.dart';
import '../../features/auth/presentation/screens/forgot_password_screen.dart';
import '../../features/auth/presentation/screens/register_screen.dart';
import '../../features/home/presentation/screens/customer_dashboard_screen.dart';
import '../../features/inbox/presentation/screens/inbox_screens.dart';
import '../../features/loans/presentation/screens/apply_screen.dart';
import '../../features/loans/presentation/screens/loan_screens.dart';
import '../../features/loans/presentation/screens/loan_step_screens.dart';
import '../../features/onboarding/domain/onboarding_models.dart';
import '../../features/onboarding/presentation/onboarding_providers.dart';
import '../../features/onboarding/presentation/screens/onboarding_screen.dart';
import '../../features/profile/presentation/screens/edit_profile_screen.dart';
import '../../features/profile/presentation/screens/profile_screen.dart';
import '../../features/public_pages/presentation/screens/about_app_screen.dart';
import '../../features/public_pages/presentation/screens/legal_policies_screen.dart';
import '../../features/security/presentation/screens/app_lock_screen.dart';
import '../../features/statements/presentation/statement_screen.dart';
import '../../features/splash/presentation/screens/splash_screen.dart';
import '../state/app_state.dart';
import '../theme/app_colors.dart';
import '../widgets/app_state_view.dart';
import '../widgets/customer_portal_shell.dart';
import '../widgets/primary_pill_button.dart';

/// Named route paths for the Customer app.
abstract final class AppRoutes {
  static const String splash = '/splash';
  static const String login = '/login';
  static const String register = '/register';
  static const String forgotPassword = '/forgot-password';
  static const String loading = '/loading';
  static const String onboarding = '/onboarding';
  static const String lock = '/lock';
  static const String dashboard = '/dashboard';
  static const String loans = '/loans';
  static const String repayments = '/repayments';
  static const String products = '/products';
  static const String profile = '/profile';
  static const String profileEdit = '/profile/edit';
  static const String about = '/about';
  static const String notifications = '/notifications';
  static const String privacy = '/privacy';
  static const String terms = '/terms';
  static const String fairPracticesCode = '/fair-practices-code';
  static const String rbiDisclosures = '/rbi-disclosures';

  static String apply(String productId) => '/apply/$productId';
  static String loan(String loanId) => '/loans/$loanId';
  static String loanKyc(String loanId) => '/loans/$loanId/kyc';
  static String loanBank(String loanId) => '/loans/$loanId/bank';
  static String loanAgreement(String loanId) => '/loans/$loanId/agreement';
  static String loanFix(String loanId) => '/loans/$loanId/fix';
  static String loanStatement(String loanId) => '/loans/$loanId/statement';
  static String loanDocuments(String loanId) => '/loans/$loanId/documents';
}

class _RouterRefreshNotifier extends ChangeNotifier {
  _RouterRefreshNotifier(Ref ref) {
    ref.listen(authStateProvider, (_, _) => notifyListeners());
    ref.listen(appSessionProvider, (_, _) => notifyListeners());
    ref.listen(onboardingProvider, (_, _) => notifyListeners());
  }
}

/// Where a visitor may be, decided from three facts: signed in? locked? onboarding finished (per the server)?
String? _redirect(Ref ref, String loc) {
  final session = ref.read(appSessionProvider);
  if (!session.hasCompletedSplash) return loc == AppRoutes.splash ? null : AppRoutes.splash;

  const publicInfoRoutes = {
    AppRoutes.about,
    AppRoutes.privacy,
    AppRoutes.terms,
    AppRoutes.fairPracticesCode,
    AppRoutes.rbiDisclosures,
  };
  if (publicInfoRoutes.contains(loc)) return null;

  final auth = ref.read(authStateProvider);
  if (auth.isLoading) return null;

  const publicRoutes = {AppRoutes.login, AppRoutes.register, AppRoutes.forgotPassword};
  if (auth.asData?.value == null) return publicRoutes.contains(loc) ? null : AppRoutes.login;
  if (session.isLocked) return loc == AppRoutes.lock ? null : AppRoutes.lock;

  final onboarding = ref.read(onboardingProvider);
  if (onboarding.isLoading) return loc == AppRoutes.loading ? null : AppRoutes.loading;
  final done = onboarding.asData?.value?.status == OnboardingStatus.completed;
  if (!done) return loc == AppRoutes.onboarding ? null : AppRoutes.onboarding;

  const setupRoutes = {
    AppRoutes.login,
    AppRoutes.register,
    AppRoutes.forgotPassword,
    AppRoutes.onboarding,
    AppRoutes.loading,
    AppRoutes.lock,
    AppRoutes.splash,
  };
  return setupRoutes.contains(loc) ? AppRoutes.dashboard : null;
}

/// Declarative GoRouter with auth, session-lock, onboarding guards, and responsive drawer shell.
final appRouterProvider = Provider<GoRouter>((ref) {
  final refreshNotifier = _RouterRefreshNotifier(ref);
  ref.onDispose(refreshNotifier.dispose);

  return GoRouter(
    initialLocation: AppRoutes.splash,
    refreshListenable: refreshNotifier,
    redirect: (context, state) => _redirect(ref, state.matchedLocation),
    errorBuilder: (context, state) => Scaffold(
      body: AppStateView(
        kind: AppStateKind.notFound,
        title: 'Page not found',
        message: 'We couldn’t find that page. Return home to continue.',
        action: PrimaryPillButton(
          label: 'Back to Home',
          onPressed: () => context.go(AppRoutes.dashboard),
        ),
      ),
    ),
    routes: [
      GoRoute(path: AppRoutes.splash, builder: (context, state) => const SplashScreen()),
      GoRoute(path: AppRoutes.login, builder: (context, state) => const LoginScreen()),
      GoRoute(path: AppRoutes.register, builder: (context, state) => const RegisterScreen()),
      GoRoute(path: AppRoutes.forgotPassword, builder: (context, state) => const ForgotPasswordScreen()),
      GoRoute(path: AppRoutes.loading, builder: (context, state) => const _LoadingScreen()),
      GoRoute(path: AppRoutes.onboarding, builder: (context, state) => const OnboardingScreen()),
      GoRoute(path: AppRoutes.lock, builder: (context, state) => const AppLockScreen()),
      GoRoute(path: AppRoutes.profileEdit, builder: (context, state) => const EditProfileScreen()),
      GoRoute(path: AppRoutes.about, builder: (context, state) => const AboutAppScreen()),
      GoRoute(path: AppRoutes.notifications, builder: (context, state) => const NotificationsScreen()),
      GoRoute(path: AppRoutes.privacy, builder: (context, state) => const LegalPoliciesScreen(initialTab: 'privacy')),
      GoRoute(path: AppRoutes.terms, builder: (context, state) => const LegalPoliciesScreen(initialTab: 'terms')),
      GoRoute(
        path: AppRoutes.fairPracticesCode,
        builder: (context, state) => const LegalPoliciesScreen(initialTab: 'fpc'),
      ),
      GoRoute(
        path: AppRoutes.rbiDisclosures,
        builder: (context, state) => const LegalPoliciesScreen(initialTab: 'rbi'),
      ),
      GoRoute(path: '/apply/:productId', builder: (context, state) => ApplyScreen(productId: state.pathParameters['productId']!)),
      GoRoute(
        path: '/loans/:loanId',
        builder: (context, state) => LoanDetailScreen(loanId: state.pathParameters['loanId']!),
        routes: [
          GoRoute(path: 'kyc', builder: (context, state) => KycScreen(loanId: state.pathParameters['loanId']!)),
          GoRoute(path: 'bank', builder: (context, state) => BankScreen(loanId: state.pathParameters['loanId']!)),
          GoRoute(path: 'agreement', builder: (context, state) => AgreementScreen(loanId: state.pathParameters['loanId']!)),
          GoRoute(path: 'fix', builder: (context, state) => FixReturnsScreen(loanId: state.pathParameters['loanId']!)),
          GoRoute(path: 'statement', builder: (context, state) => StatementScreen(loanId: state.pathParameters['loanId']!)),
          GoRoute(path: 'documents', builder: (context, state) => LoanDocumentsScreen(loanId: state.pathParameters['loanId']!)),
        ],
      ),
      ShellRoute(
        builder: (context, state, child) => CustomerPortalShell(
          currentRoute: state.uri.toString(),
          child: child,
        ),
        routes: [
          GoRoute(
            path: AppRoutes.dashboard,
            builder: (context, state) => const CustomerDashboardScreen(),
          ),
          GoRoute(path: AppRoutes.loans, builder: (context, state) => const MyLoansScreen()),
          GoRoute(path: AppRoutes.repayments, builder: (context, state) => const RepaymentsScreen()),
          GoRoute(path: AppRoutes.products, builder: (context, state) => const ProductsScreen()),
          GoRoute(
            path: AppRoutes.profile,
            builder: (context, state) => const ProfileScreen(),
          ),
        ],
      ),
    ],
  );
});

class _LoadingScreen extends StatelessWidget {
  const _LoadingScreen();

  @override
  Widget build(BuildContext context) => const Scaffold(
        backgroundColor: AppColors.background,
        body: Center(child: CircularProgressIndicator(color: AppColors.primary)),
      );
}
