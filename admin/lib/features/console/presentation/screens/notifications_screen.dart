import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/router/app_routes.dart';
import '../../../../core/ui/app_empty_state.dart';
import '../../domain/console_models.dart';
import '../console_providers.dart';

final _when = DateFormat('d MMM, h:mm a');

/// The team's shared inbox. Opening one marks it read and goes to its loan.
class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feed = ref.watch(notificationsProvider);
    return feed.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(
        child: SingleChildScrollView(
          child: AppErrorState(description: consoleError(e), onRetry: () => ref.invalidate(notificationsProvider), retryLabel: 'Retry'),
        ),
      ),
      data: (f) => RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(notificationsProvider);
          await ref.read(notificationsProvider.future);
        },
        child: ListView(padding: const EdgeInsets.all(16), children: [
          if (f.unread > 0)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () async {
                  try {
                    await ref.read(consoleRepositoryProvider).markRead(all: true);
                  } on ApiException {
                    // The list below is re-read either way; a failed mark leaves the items unread.
                  }
                  ref.invalidate(notificationsProvider);
                },
                child: const Text('Mark all read'),
              ),
            ),
          if (f.items.isEmpty) const AppEmptyState(icon: LucideIcons.bellOff, title: 'No notifications yet.', description: 'Alerts about applications and payments appear here.'),
          for (final n in f.items) NotificationTile(item: n),
        ]),
      ),
    );
  }
}

/// One notification row, shared with the home overview.
class NotificationTile extends ConsumerWidget {
  const NotificationTile({super.key, required this.item});

  final AdminNotification item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: item.read ? null : cs.primaryContainer.withValues(alpha: 0.4),
      child: ListTile(
        title: Text(item.title, style: TextStyle(fontWeight: item.read ? FontWeight.w500 : FontWeight.w700)),
        subtitle: Text([item.body, if (item.createdAt != null) _when.format(item.createdAt!)].where((s) => s.isNotEmpty).join('\n')),
        isThreeLine: item.createdAt != null && item.body.isNotEmpty,
        trailing: item.read ? null : Icon(Icons.circle, size: 10, color: cs.primary),
        onTap: () async {
          final router = GoRouter.of(context);
          if (!item.read) {
            try {
              await ref.read(consoleRepositoryProvider).markRead(ids: [item.id]);
            } on ApiException {
              // Opening the loan matters more than the read mark.
            }
            ref.invalidate(notificationsProvider);
          }
          if (item.loanId != null) router.go(AppRoutes.request(item.loanId!));
        },
      ),
    );
  }
}
