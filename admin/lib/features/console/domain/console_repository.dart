import 'console_models.dart';

/// Console-wide reads (counts, notifications). Screens depend on this interface; HTTP lives in `data/`.
abstract interface class ConsoleRepository {
  Future<AdminOverview> overview();
  Future<NotificationFeed> notifications();

  /// Money and activity figures for the dashboard (needs `reports.read`).
  Future<AdminKpis> kpis();

  /// Marks the given notifications read, or all of them. The inbox is shared by the whole team.
  Future<void> markRead({List<String>? ids, bool all = false});
}
