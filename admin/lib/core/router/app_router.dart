import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/auth/presentation/screens/login_screen.dart';
import '../../features/catalog/domain/catalog_models.dart';
import '../../features/catalog/presentation/catalog_providers.dart';
import '../../features/catalog/presentation/screens/charges_screen.dart';
import '../../features/catalog/presentation/screens/product_form_screen.dart';
import '../../features/catalog/presentation/screens/products_screen.dart';
import '../../features/console/presentation/screens/notifications_screen.dart';
import '../../features/console/presentation/screens/overview_screen.dart';
import '../../features/loans/domain/loan_models.dart';
import '../../features/loans/presentation/screens/loan_detail_screen.dart';
import '../../features/loans/presentation/screens/loans_queue_screen.dart';
import '../../features/splash/presentation/screens/splash_screen.dart';
import '../shell/admin_shell.dart';
import '../state/app_state.dart';
import '../ui/app_state_view.dart';
import 'app_routes.dart';
import 'feature_routes.dart';

class _RouterRefreshNotifier extends ChangeNotifier {
  _RouterRefreshNotifier(Ref ref) {
    ref.listen(authStateProvider, (_, _) => notifyListeners());
    ref.listen(appSessionProvider, (_, _) => notifyListeners());
  }
}

/// Declarative GoRouter with auth & session-lock redirect guards. Everything signed-in renders inside [AdminShell].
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
      if (loc == AppRoutes.login || loc == AppRoutes.lock || loc == AppRoutes.splash) {
        return AppRoutes.home;
      }
      return AppRoutes.legacyRedirects[loc];
    },
    errorBuilder: (context, state) => Scaffold(
      body: Center(
        child: AppStateView.notFound(
          title: 'Page not found',
          message: 'That console page does not exist or has been moved.',
          actionLabel: 'Back to Home',
          onAction: () => context.go(AppRoutes.home),
        ),
      ),
    ),
    routes: [
      GoRoute(path: AppRoutes.splash, builder: (context, state) => const SplashScreen()),
      GoRoute(path: AppRoutes.login, builder: (context, state) => const AdminLoginScreen()),
      GoRoute(path: AppRoutes.lock, builder: (context, state) => const _AppLockPlaceholderScreen()),
      ShellRoute(
        builder: (context, state, child) => AdminShell(route: state.uri.path, child: child),
        routes: [
          GoRoute(path: AppRoutes.home, builder: (context, state) => const OverviewScreen()),
          GoRoute(path: AppRoutes.notifications, builder: (context, state) => const NotificationsScreen()),
          GoRoute(path: AppRoutes.underReview, builder: (context, state) => const LoansQueueScreen(status: LoanStatus.underReview)),
          GoRoute(path: AppRoutes.approved, builder: (context, state) => const LoansQueueScreen(status: LoanStatus.approved)),
          GoRoute(path: AppRoutes.active, builder: (context, state) => const LoansQueueScreen(status: LoanStatus.active)),
          GoRoute(path: AppRoutes.closed, builder: (context, state) => const LoansQueueScreen(status: LoanStatus.closed)),
          GoRoute(path: AppRoutes.rejected, builder: (context, state) => const LoansQueueScreen(status: LoanStatus.rejected)),
          GoRoute(path: AppRoutes.requests, builder: (context, state) => const LoansQueueScreen()),
          GoRoute(path: '${AppRoutes.requests}/:id', builder: (context, state) => LoanDetailScreen(loanId: state.pathParameters['id']!)),
          GoRoute(path: AppRoutes.products, builder: (context, state) => const ProductsScreen()),
          GoRoute(path: AppRoutes.productCreate, builder: (context, state) => const ProductFormScreen()),
          GoRoute(path: '${AppRoutes.products}/:id/edit', builder: (context, state) => _ProductEditPage(productId: state.pathParameters['id']!, passed: state.extra as LoanProduct?)),
          GoRoute(path: AppRoutes.charges, builder: (context, state) => const ChargesScreen()),
          ...featureRoutes,
        ],
      ),
    ],
  );
});

/// Edit page for one product. The list passes the product along; a page opened directly (or reloaded) finds it by id.
class _ProductEditPage extends ConsumerWidget {
  const _ProductEditPage({required this.productId, this.passed});

  final String productId;
  final LoanProduct? passed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (passed != null) return ProductFormScreen(product: passed);
    return ref.watch(productsProvider).when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => Center(child: TextButton(onPressed: () => ref.invalidate(productsProvider), child: const Text('Could not load. Retry'))),
          data: (list) {
            final found = list.where((p) => p.productId == productId);
            return found.isEmpty
                ? const Center(child: AppStateView.notFound(title: 'Product not found', message: 'That loan product was not found.'))
                : ProductFormScreen(product: found.first);
          },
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
              Text('Session Locked', style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: () => ref.read(appSessionProvider.notifier).unlockSession(),
                child: const Text('Unlock'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
