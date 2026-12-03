import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/admin_permissions.dart';
import '../../../core/network/api_client.dart';
import '../../auth/presentation/auth_providers.dart';
import '../data/console_api_repository.dart';
import '../domain/console_models.dart';
import '../domain/console_repository.dart';

/// The only place the concrete repository is chosen; override in tests with a fake.
final consoleRepositoryProvider = Provider<ConsoleRepository>((ref) => ConsoleApiRepository(ref.watch(apiClientProvider)));

/// Counts for the navigation badges and the home overview. The shell re-reads them every 30 seconds.
final overviewProvider = FutureProvider.autoDispose<AdminOverview>(
  (ref) => ref.watch(consoleRepositoryProvider).overview(),
  retry: (_, _) => null,
);

/// Dashboard money figures. Roles without `reports.read` get null (the dashboard then shows the work queues only).
final kpisProvider = FutureProvider.autoDispose<AdminKpis?>(
  (ref) async {
    final role = ref.watch(adminProfileProvider).value?.role;
    if (!roleCan(role, AdminPermission.reportsRead)) return null;
    return ref.watch(consoleRepositoryProvider).kpis();
  },
  retry: (_, _) => null,
);

final notificationsProvider = FutureProvider.autoDispose<NotificationFeed>(
  (ref) => ref.watch(consoleRepositoryProvider).notifications(),
  retry: (_, _) => null,
);

/// Whether the server enforces "a different person confirms the payout". Until the overview loads, assume it does
/// (the stricter reading hides a button rather than offering one that would be refused).
final payoutSeparationProvider = Provider<bool>((ref) => ref.watch(overviewProvider).value?.payoutSeparation ?? true);

/// Re-reads everything the shell shows. Call after actions that change counts.
void refreshConsole(WidgetRef ref) {
  ref.invalidate(overviewProvider);
  ref.invalidate(kpisProvider);
  ref.invalidate(notificationsProvider);
}

/// Message for a failed console read (used by the cards and the list).
String consoleError(Object e) => e is ApiException ? e.message : 'Could not load. Please try again.';
