import 'package:admin/core/router/app_routes.dart';
import 'package:admin/core/shell/admin_shell.dart';
import 'package:admin/features/auth/domain/admin_auth_repository.dart';
import 'package:admin/features/auth/presentation/auth_providers.dart';
import 'package:admin/features/console/domain/console_models.dart';
import 'package:admin/features/console/domain/console_repository.dart';
import 'package:admin/features/console/presentation/console_providers.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class _Console implements ConsoleRepository {
  @override
  Future<AdminOverview> overview() async => AdminOverview.fromJson({});
  @override
  Future<AdminKpis> kpis() async => AdminKpis.fromJson({});
  @override
  Future<NotificationFeed> notifications() async => NotificationFeed.fromJson({'unread': 0, 'notifications': []});
  @override
  Future<void> markRead({List<String>? ids, bool all = false}) async {}
}

const _me = AdminProfile(adminId: 'a', email: 'a@x.in', name: 'Admin', role: 'super_admin');

void main() {
  // Every console page is opened with `go`, so it is alone on the stack: the shell's PopScope must send Android back
  // to the page's parent instead of letting the app close.
  testWidgets('Android back walks a detail page up to home; home needs a second press to leave', (t) async {
    final exits = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.pop') exits.add(call.method);
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

    final router = GoRouter(initialLocation: AppRoutes.home, routes: [
      ShellRoute(
        builder: (_, state, child) => AdminShell(route: state.uri.path, child: child),
        routes: [
          GoRoute(path: AppRoutes.home, builder: (_, _) => const Text('home page')),
          GoRoute(path: AppRoutes.grievances, builder: (_, _) => const Text('complaints page')),
          GoRoute(path: '${AppRoutes.grievances}/:id', builder: (_, _) => const Text('complaint page')),
        ],
      ),
    ]);
    addTearDown(router.dispose);
    await t.pumpWidget(ProviderScope(
      overrides: [consoleRepositoryProvider.overrideWithValue(_Console()), adminProfileProvider.overrideWith((ref) async => _me)],
      child: MaterialApp.router(routerConfig: router),
    ));
    router.go(AppRoutes.grievance('grv_1')); // as from a notification
    await t.pumpAndSettle();
    expect(find.text('complaint page'), findsOneWidget);

    Future<void> back() async {
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
    }

    await back();
    expect(find.text('complaints page'), findsOneWidget);
    await back();
    expect(find.text('home page'), findsOneWidget);
    await back();
    expect(find.text('Press back again to exit'), findsOneWidget);
    expect(exits, isEmpty);
    await back();
    expect(exits, ['SystemNavigator.pop']);

    await t.pumpWidget(const SizedBox()); // disposes the shell and its refresh timer
  });
}
