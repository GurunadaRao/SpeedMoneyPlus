import 'package:material_ui/material_ui.dart';

import 'app_state_view.dart';

/// Existing API for "nothing here yet"; renders [AppStateView.empty] (no surrounding card).
class AppEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;
  final String? actionLabel;
  final VoidCallback? onAction;
  final IconData? actionIcon;

  const AppEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    this.actionLabel,
    this.onAction,
    this.actionIcon,
  });

  @override
  Widget build(BuildContext context) {
    return AppStateView.empty(
      icon: icon,
      title: title,
      message: description,
      actionLabel: actionLabel,
      actionIcon: actionIcon,
      onAction: onAction,
    );
  }
}

/// Existing API for a failed load; renders [AppStateView.error]. [onRetry] must repeat the failed request.
class AppErrorState extends StatelessWidget {
  final String title;
  final String description;
  final VoidCallback? onRetry;
  final String retryLabel;

  const AppErrorState({
    super.key,
    this.title = 'Something went wrong',
    this.description = "We couldn't load this. Check your connection and try again.",
    this.onRetry,
    this.retryLabel = 'Try again',
  });

  @override
  Widget build(BuildContext context) {
    return AppStateView.error(
      title: title,
      message: description,
      onRetry: onRetry,
      retryLabel: retryLabel,
    );
  }
}
