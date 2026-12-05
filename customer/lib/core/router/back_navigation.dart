import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'app_router.dart';

/// Android back on a page with nothing under it closes the app. That is every page opened with `go`: drawer pages,
/// a loan opened after apply / KYC / bank / e-sign, a push-notification or banner link. This dispatcher runs the
/// normal pop first (dialogs, drawers, PopScope, pushed pages); only when nothing could pop does it open the page's
/// parent from [parentOf]. A null parent (home, sign-in, onboarding, lock) lets the app close as usual.
class BackToParentDispatcher extends RootBackButtonDispatcher {
  BackToParentDispatcher(this._router, this._parentOf);

  final GoRouter _router;
  final String? Function(String location) _parentOf;

  @override
  Future<bool> didPopRoute() async {
    if (await super.didPopRoute()) return true;
    final parent = _parentOf(_router.state.uri.path);
    if (parent == null) return false;
    _router.go(parent);
    return true;
  }
}

/// [router] with the back-to-parent rule, for `MaterialApp.router(routerConfig: ...)`.
RouterConfig<Object> backAwareRouterConfig(GoRouter router, String? Function(String location) parentOf) => RouterConfig(
      routeInformationProvider: router.routeInformationProvider,
      routeInformationParser: router.routeInformationParser,
      routerDelegate: router.routerDelegate,
      backButtonDispatcher: BackToParentDispatcher(router, parentOf),
    );

/// Where Android back goes when the current page has nothing under it. Null = leave the app.
String? customerBackTarget(String location) {
  const exits = {
    AppRoutes.dashboard,
    AppRoutes.login,
    AppRoutes.onboarding,
    AppRoutes.lock,
    AppRoutes.splash,
    AppRoutes.loading,
  };
  if (exits.contains(location)) return null;
  if (location == AppRoutes.register || location == AppRoutes.forgotPassword) return AppRoutes.login;
  if (location == AppRoutes.profileEdit) return AppRoutes.profile;
  if (location.startsWith('${AppRoutes.loans}/')) return location.substring(0, location.lastIndexOf('/')); // kyc → loan → loans
  if (location.startsWith('/apply/')) return AppRoutes.products;
  return AppRoutes.dashboard;
}

final appRouterConfigProvider = Provider<RouterConfig<Object>>(
  (ref) => backAwareRouterConfig(ref.watch(appRouterProvider), customerBackTarget),
);
