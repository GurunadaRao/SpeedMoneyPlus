import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/auth/presentation/login_screen.dart';
import '../../features/field/presentation/screens/account_screens.dart';
import '../../features/field/presentation/screens/collect_screen.dart';
import '../../features/field/presentation/screens/home_screen.dart';
import '../../features/field/presentation/screens/loan_screens.dart';
import '../../features/field/presentation/screens/visit_screen.dart';
import '../../features/splash/presentation/screens/splash_screen.dart';
import '../state/app_state.dart';

/// Named route paths for the Agent app.
abstract final class AppRoutes {
  static const String splash = '/splash';
  static const String login = '/login';
  static const String lock = '/lock';
  static const String dashboard = '/dashboard';
  static const String loans = '/loans';
  static const String collections = '/collections';
  static const String profile = '/profile';
  static const String followUps = '/follow-ups';
  static const String performance = '/performance';
  static const String conduct = '/conduct';

  static String loan(String loanId) => '/loans/$loanId';
  static String visit(String loanId) => '/loans/$loanId/visit';
  static String collect(String loanId) => '/loans/$loanId/collect';
  static String history(String loanId) => '/loans/$loanId/history';
}

class _RouterRefreshNotifier extends ChangeNotifier {
  _RouterRefreshNotifier(Ref ref) {
    ref.listen(authStateProvider, (_, _) => notifyListeners());
    ref.listen(appSessionProvider, (_, _) => notifyListeners());
  }
}

/// Declarative GoRouter with auth & session-lock redirect guards.
final appRouterProvider = Provider<GoRouter>((ref) {
  final refreshNotifier = _RouterRefreshNotifier(ref);
  ref.onDispose(refreshNotifier.dispose);

  return GoRouter(
    initialLocation: AppRoutes.splash,
    refreshListenable: refreshNotifier,
    redirect: (context, state) {
      final session = ref.read(appSessionProvider);
      final loc = state.matchedLocation;

      if (!session.hasCompletedSplash) {
        return loc == AppRoutes.splash ? null : AppRoutes.splash;
      }

      final authAsync = ref.read(authStateProvider);
      if (authAsync.isLoading) return null;

      final isSignedIn = authAsync.asData?.value != null;
      final isLocked = session.isLocked;

      if (!isSignedIn) {
        return loc == AppRoutes.login ? null : AppRoutes.login;
      }
      if (isLocked) {
        return loc == AppRoutes.lock ? null : AppRoutes.lock;
      }
      if (loc == AppRoutes.login ||
          loc == AppRoutes.lock ||
          loc == AppRoutes.splash) {
        return AppRoutes.dashboard;
      }
      return null;
    },
    routes: [
      GoRoute(
        path: AppRoutes.splash,
        builder: (context, state) => const SplashScreen(),
      ),
      GoRoute(
        path: AppRoutes.login,
        builder: (context, state) => const LoginScreen(),
      ),
      GoRoute(
        path: AppRoutes.lock,
        builder: (context, state) => const _AppLockPlaceholderScreen(),
      ),
      GoRoute(
        path: '/loans/:loanId',
        builder: (context, state) => LoanDetailScreen(loanId: state.pathParameters['loanId']!),
        routes: [
          GoRoute(path: 'visit', builder: (context, state) => VisitScreen(loanId: state.pathParameters['loanId']!)),
          GoRoute(path: 'collect', builder: (context, state) => CollectScreen(loanId: state.pathParameters['loanId']!)),
          GoRoute(path: 'history', builder: (context, state) => HistoryScreen(loanId: state.pathParameters['loanId']!)),
        ],
      ),
      GoRoute(path: AppRoutes.followUps, builder: (context, state) => const FollowUpsScreen()),
      GoRoute(path: AppRoutes.performance, builder: (context, state) => const PerformanceScreen()),
      GoRoute(path: AppRoutes.conduct, builder: (context, state) => const ConductScreen()),
      ShellRoute(
        builder: (context, state, child) => _AgentShell(child: child),
        routes: [
          GoRoute(
            path: AppRoutes.dashboard,
            builder: (context, state) => const HomeScreen(),
          ),
          GoRoute(
            path: AppRoutes.loans,
            builder: (context, state) => const LoansScreen(),
          ),
          GoRoute(
            path: AppRoutes.collections,
            builder: (context, state) => const HandoversScreen(),
          ),
          GoRoute(
            path: AppRoutes.profile,
            builder: (context, state) => const ProfileScreen(),
          ),
        ],
      ),
    ],
  );
});

class _AgentShell extends ConsumerWidget {
  const _AgentShell({required this.child});

  final Widget child;

  static const _tabs = [
    AppRoutes.dashboard,
    AppRoutes.loans,
    AppRoutes.collections,
    AppRoutes.profile,
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentIndex = ref.watch(appSessionProvider).selectedTab;
    return Scaffold(
      appBar: AppBar(
        title: const Text('SpeedMoney Agent', maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Lock App',
            icon: const Icon(Icons.lock_outline),
            onPressed: () => ref.read(appSessionProvider.notifier).lockSession(),
          ),
        ],
      ),
      body: child,
      bottomNavigationBar: NavigationBar(
        selectedIndex: currentIndex,
        onDestinationSelected: (index) {
          ref.read(appSessionProvider.notifier).setTab(index);
          context.go(_tabs[index]);
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.analytics_outlined),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            label: 'Loans',
          ),
          NavigationDestination(
            icon: Icon(Icons.account_balance_wallet_outlined),
            label: 'Cash',
          ),
          NavigationDestination(
            icon: Icon(Icons.badge_outlined),
            label: 'Profile',
          ),
        ],
      ),
    );
  }
}

class _AppLockPlaceholderScreen extends ConsumerWidget {
  const _AppLockPlaceholderScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline, size: 48),
              const SizedBox(height: 16),
              Text(
                'Session Locked',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: () =>
                    ref.read(appSessionProvider.notifier).unlockSession(),
                child: const Text('Unlock'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

