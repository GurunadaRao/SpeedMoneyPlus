import 'package:admin/core/router/app_routes.dart';
import 'package:admin/core/shell/admin_shell.dart';
import 'package:admin/features/auth/domain/admin_auth_repository.dart';
import 'package:admin/features/auth/presentation/auth_providers.dart';
import 'package:admin/features/auth/presentation/screens/login_screen.dart';
import 'package:admin/features/banners/data/banners_repository.dart';
import 'package:admin/features/banners/domain/banner_models.dart';
import 'package:admin/features/banners/presentation/banner_editor_screen.dart';
import 'package:admin/features/banners/presentation/banners_screen.dart';
import 'package:admin/features/console/domain/console_models.dart';
import 'package:admin/features/console/domain/console_repository.dart';
import 'package:admin/features/console/presentation/console_providers.dart';
import 'package:admin/features/console/presentation/screens/notifications_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'support/viewport.dart';

const _longTitle = 'Payment of ₹2,16,667 received for a loan belonging to Venkata Subramanian Ramakrishnan';
const _longBody = 'The instalment was collected in cash by the field agent and is waiting for the cash handover to be confirmed by the back office team.';

class _Console implements ConsoleRepository {
  @override
  Future<AdminOverview> overview() async => AdminOverview.fromJson({'awaitingReview': 125, 'bankToVerify': 42, 'readyForPayout': 11, 'overdue': 1999});
  @override
  Future<AdminKpis> kpis() async => AdminKpis.fromJson({});
  @override
  Future<NotificationFeed> notifications() async => NotificationFeed.fromJson({
        'unread': 2,
        'notifications': [
          for (var i = 0; i < 3; i++) {'id': 'n$i', 'type': 'payment', 'title': _longTitle, 'body': _longBody, 'read': i == 2, 'loanId': 'ln_1', 'createdAt': '2026-12-03T05:00:00.000Z'},
        ],
      });
  @override
  Future<void> markRead({List<String>? ids, bool all = false}) async {}
}

class _Banners implements BannersRepository {
  @override
  Future<List<HomeBanner>> list() async => const [
        HomeBanner(
          bannerId: 'b1', title: 'Festival offer: instant personal loans at the lowest rates of the year for everyone', subtitle: 'Apply in minutes and get the money in your account the very same day with no paperwork',
          badgeText: 'LIMITED TIME OFFER ONLY', ctaLabel: 'Apply now', ctaRoute: '/apply', active: true, order: 1, imageUrl: null,
        ),
      ];
  @override
  Future<HomeBanner> create(BannerDraft d) => throw UnimplementedError();
  @override
  Future<HomeBanner> update(String id, BannerDraft d) => throw UnimplementedError();
  @override
  Future<void> delete(String id) async {}
  @override
  Future<HomeBanner> uploadImage(String id, List<int> bytes, {required String contentType}) => throw UnimplementedError();
  @override
  String imageUrl(String path) => 'http://test$path';
}

const _me = AdminProfile(adminId: 'a', email: 'a@x.in', name: 'Venkata Subramanian Ramakrishnan', role: 'super_admin');

Future<void> _pump(WidgetTester t, Widget screen, {List<Override> overrides = const []}) async {
  applyViewport(t, const Size(400, 800));
  final router = GoRouter(routes: [GoRoute(path: '/', builder: (_, _) => Scaffold(body: screen))]);
  await t.pumpWidget(const SizedBox());
  await t.pumpWidget(ProviderScope(
    overrides: [
      consoleRepositoryProvider.overrideWithValue(_Console()),
      bannersRepositoryProvider.overrideWithValue(_Banners()),
      adminProfileProvider.overrideWith((ref) async => _me),
      ...overrides,
    ],
    child: MaterialApp.router(routerConfig: router),
  ));
  await t.pumpAndSettle();
}

void main() {
  overflowSweep('notifications, banners list and editor', (t) async {
    await _pump(t, const NotificationsScreen());
    await _pump(t, const BannersScreen());
    await _pump(t, const BannerEditorScreen());
  });

  overflowSweep('sign-in screen', (t) async {
    await _pump(t, const AdminLoginScreen());
  });

  overflowSweep('console shell with long name, drawer and sidebar', (t) async {
    applyViewport(t, const Size(400, 800));
    final router = GoRouter(initialLocation: AppRoutes.home, routes: [
      GoRoute(path: AppRoutes.home, builder: (_, _) => const AdminShell(route: AppRoutes.home, child: Center(child: Text('page')))),
    ]);
    await t.pumpWidget(ProviderScope(
      overrides: [consoleRepositoryProvider.overrideWithValue(_Console()), adminProfileProvider.overrideWith((ref) async => _me)],
      child: MaterialApp.router(routerConfig: router),
    ));
    await t.pumpAndSettle();
    final narrow = t.view.physicalSize.width < kDesktopBreakpoint;
    if (narrow) {
      await t.tap(find.byTooltip('Open menu'));
      await t.pumpAndSettle();
    }
  });

  // The sweep sizes are all below the desktop breakpoint, so the sidebar layout gets its own check.
  testWidgets('overflow: console sidebar, expanded and collapsed @1280x800 x1.3', (t) async {
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final router = GoRouter(initialLocation: AppRoutes.home, routes: [
      GoRoute(path: AppRoutes.home, builder: (_, _) => const AdminShell(route: AppRoutes.home, child: Center(child: Text('page')))),
    ]);
    await t.pumpWidget(ProviderScope(
      overrides: [consoleRepositoryProvider.overrideWithValue(_Console()), adminProfileProvider.overrideWith((ref) async => _me)],
      child: MaterialApp.router(routerConfig: router),
    ));
    await t.pumpAndSettle();
    expect(find.byTooltip('Collapse sidebar'), findsOneWidget);
    await t.tap(find.byTooltip('Collapse sidebar'));
    await t.pumpAndSettle();
    expect(find.byTooltip('Expand sidebar'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
