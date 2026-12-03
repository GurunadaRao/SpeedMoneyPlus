import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../network/api_client.dart';
import '../ui/app_empty_state.dart';

/// Message for a failed read or action: the server's mapped copy for an `ApiException`, a generic line otherwise.
String errorText(Object e) => e is ApiException ? e.message : 'Something went wrong. Please try again.';

/// Shows a short message at the bottom of the console.
void showSnack(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));

/// Loading / error-with-retry / data states for one provider, so every list page handles them the same way.
class AsyncView<T> extends StatelessWidget {
  const AsyncView({super.key, required this.value, required this.onRetry, required this.data});

  final AsyncValue<T> value;
  final VoidCallback onRetry;
  final Widget Function(T data) data;

  @override
  Widget build(BuildContext context) => value.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: SingleChildScrollView(
            child: AppErrorState(description: errorText(e), onRetry: onRetry, retryLabel: 'Retry'),
          ),
        ),
        data: data,
      );
}

/// A pull-to-refresh list that still shows an empty message (a bare ListView so the gesture works with no rows).
class RefreshableList extends StatelessWidget {
  const RefreshableList({super.key, required this.onRefresh, required this.emptyText, required this.children});

  final Future<void> Function() onRefresh;
  final String emptyText;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => RefreshIndicator(
        onRefresh: onRefresh,
        child: children.isEmpty
            ? ListView(children: [
                const SizedBox(height: 80),
                AppEmptyState(icon: LucideIcons.inbox, title: emptyText, description: 'Pull down to refresh.'),
              ])
            : ListView(padding: const EdgeInsets.all(16), children: children),
      );
}
