import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/router/app_router.dart';
import '../../../core/state/app_state.dart';
import '../domain/push_links.dart';
import 'push_coordinator.dart';

/// App-start wiring for pushes: token registration plus tap navigation. Read once from `main`, never in tests.
/// A tap that arrives before the splash finishes (cold start) waits until the app first lands on the dashboard,
/// so the normal sign-in / lock / onboarding redirects run first.
final pushBootstrapProvider = Provider<void>((ref) {
  ref.watch(pushRegistrationProvider);
  final router = ref.watch(appRouterProvider);
  String? pending;

  void flushPending() {
    if (pending == null || router.routerDelegate.currentConfiguration.uri.path != AppRoutes.dashboard) return;
    final route = pending!;
    pending = null;
    router.go(route);
  }

  router.routerDelegate.addListener(flushPending);
  ref.onDispose(() => router.routerDelegate.removeListener(flushPending));

  unawaited(ref.read(pushCoordinatorProvider).start((link) {
    final route = routeForPushLink(link);
    if (ref.read(appSessionProvider).hasCompletedSplash) {
      router.go(route);
    } else {
      pending = route;
    }
  }));
});
