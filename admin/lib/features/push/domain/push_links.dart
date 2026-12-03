import '../../../core/router/app_routes.dart';

final _id = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

/// Maps a push `link` to an admin route. `/admin/requests/<per_id>` is a profile-edit request (not a loan), so it
/// opens the profile-requests queue. Anything unknown or malformed opens the notifications inbox.
String routeForPushLink(String? link) {
  final uri = Uri.tryParse(link ?? '');
  if (uri == null || uri.hasScheme || uri.hasAuthority) return AppRoutes.notifications;
  return switch (uri.pathSegments) {
    ['admin', 'loans', final id] when _id.hasMatch(id) => AppRoutes.request(id),
    ['admin', 'requests', final id] when _id.hasMatch(id) => AppRoutes.profileRequests,
    _ => AppRoutes.notifications,
  };
}
