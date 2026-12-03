import '../../../core/router/app_router.dart';

final _id = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

/// Maps a push `link` to an app route. Anything unknown or malformed opens the inbox.
String routeForPushLink(String? link) {
  final uri = Uri.tryParse(link ?? '');
  if (uri == null || uri.hasScheme || uri.hasAuthority) return AppRoutes.notifications;
  return switch (uri.pathSegments) {
    ['loans', final id] when _id.hasMatch(id) => AppRoutes.loan(id),
    ['profile'] => AppRoutes.profile,
    _ => AppRoutes.notifications,
  };
}
