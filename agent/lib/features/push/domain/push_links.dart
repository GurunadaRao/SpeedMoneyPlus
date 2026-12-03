import '../../../core/router/app_router.dart';

final _id = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

/// Maps a push `link` to an app route. The agent app has no inbox, so anything unknown or malformed opens home.
String routeForPushLink(String? link) {
  final uri = Uri.tryParse(link ?? '');
  if (uri == null || uri.hasScheme || uri.hasAuthority) return AppRoutes.dashboard;
  return switch (uri.pathSegments) {
    ['loans', final id] when _id.hasMatch(id) => AppRoutes.loan(id),
    _ => AppRoutes.dashboard,
  };
}
