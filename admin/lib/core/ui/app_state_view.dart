import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/app_semantic_colors.dart';
import '../theme/app_tokens.dart';
import 'app_button.dart';
import 'app_card.dart';

enum AppStateKind { empty, noResults, error, offline, notFound, emptyInbox, emptyDocuments, accessDenied }

const _stateAssets = <AppStateKind, String>{
  AppStateKind.empty: 'assets/images/states/state_empty.png',
  AppStateKind.noResults: 'assets/images/states/state_no_results.png',
  AppStateKind.error: 'assets/images/states/state_error.png',
  AppStateKind.offline: 'assets/images/states/state_offline.png',
  AppStateKind.notFound: 'assets/images/states/state_404.png',
  AppStateKind.emptyInbox: 'assets/images/states/state_empty_inbox.png',
  AppStateKind.emptyDocuments: 'assets/images/states/state_empty_docs.png',
  AppStateKind.accessDenied: 'assets/images/states/state_access_denied.png',
};

/// Pre-warms core state PNGs in Flutter's [ImageCache] so empty/error views render with zero decode delay.
Future<void> precacheStateIllustrations(BuildContext context) async {
  for (final path in _stateAssets.values) {
    if (!context.mounted) return;
    await precacheImage(AssetImage(path), context).catchError((_) {});
  }
}

/// Full-area state for a data screen: nothing here yet, the load failed, no connection, or not found.
/// Centered, no surrounding card, one optional action. An error is never rendered as an empty state, and a
/// retry button retries the same request (it does not navigate away).
class AppStateView extends StatelessWidget {
  final AppStateKind kind;
  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final IconData? actionIcon;
  final VoidCallback? onAction;

  const AppStateView({
    super.key,
    required this.kind,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.actionIcon,
    this.onAction,
  });

  /// "Nothing here yet" / "no results for this filter".
  const AppStateView.empty({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.actionIcon,
    this.onAction,
  }) : kind = AppStateKind.empty;

  /// A load that failed. [onRetry] must repeat the failed request.
  const AppStateView.error({
    super.key,
    this.title = 'Something went wrong',
    this.message = "We couldn't load this. Check your connection and try again.",
    VoidCallback? onRetry,
    String retryLabel = 'Try again',
  })  : kind = AppStateKind.error,
        icon = LucideIcons.alertCircle,
        actionLabel = onRetry == null ? null : retryLabel,
        actionIcon = LucideIcons.refreshCw,
        onAction = onRetry;

  const AppStateView.offline({
    super.key,
    this.title = 'No internet connection',
    this.message = 'Connect to the internet and try again.',
    VoidCallback? onRetry,
    String retryLabel = 'Try again',
  })  : kind = AppStateKind.offline,
        icon = LucideIcons.wifiOff,
        actionLabel = onRetry == null ? null : retryLabel,
        actionIcon = LucideIcons.refreshCw,
        onAction = onRetry;

  const AppStateView.notFound({
    super.key,
    this.title = 'Not found',
    this.message = 'This item may have been removed.',
    this.actionLabel,
    this.onAction,
  })  : kind = AppStateKind.notFound,
        icon = LucideIcons.fileQuestionMark,
        actionIcon = null;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final iconColor = kind == AppStateKind.error ? cs.error : cs.onSurfaceVariant;
    final assetPath = _stateAssets[kind]!;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cachePx = (136 * dpr).round().clamp(136, 512);

    return Semantics(
      container: true,
      liveRegion: kind == AppStateKind.error || kind == AppStateKind.offline,
      child: SizedBox(
        width: double.infinity,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeFocus(
                child: RepaintBoundary(
                  child: SizedBox(
                    height: 136,
                    child: Image.asset(
                      assetPath,
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                      filterQuality: FilterQuality.medium,
                      cacheWidth: cachePx,
                      errorBuilder: (_, _, _) => Icon(icon, size: AppIconSize.xl, color: iconColor),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(title, textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
              const SizedBox(height: AppSpacing.xs),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Text(
                  message,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
              if (actionLabel != null && onAction != null) ...[
                const SizedBox(height: AppSpacing.lg),
                AppButton(
                  label: actionLabel!,
                  icon: actionIcon,
                  variant: AppButtonVariant.tonal,
                  onPressed: onAction,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

enum AppResultTone { success, warning, error }

/// Full-page confirmation of a completed action (application submitted, agreement signed, EMI paid).
/// Details must come from the server or the shared pricing code; never show invented references here.
class AppResultView extends StatelessWidget {
  final AppResultTone tone;
  final String title;
  final String? message;

  /// Summary rows, usually `AppDetailRow`s (amount, reference, date).
  final List<Widget> details;
  final String primaryLabel;
  final VoidCallback? onPrimary;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  const AppResultView({
    super.key,
    this.tone = AppResultTone.success,
    required this.title,
    this.message,
    this.details = const [],
    required this.primaryLabel,
    required this.onPrimary,
    this.secondaryLabel,
    this.onSecondary,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final app = context.appColors;
    final (Color color, IconData icon) = switch (tone) {
      AppResultTone.success => (app.success, LucideIcons.checkCircle2),
      AppResultTone.warning => (app.warning, LucideIcons.alertTriangle),
      AppResultTone.error => (cs.error, LucideIcons.alertCircle),
    };

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: AppSizes.contentForm),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(icon, size: AppIconSize.hero, color: color),
              const SizedBox(height: AppSpacing.md),
              Semantics(
                header: true,
                liveRegion: true,
                child: Text(title, textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
              ),
              if (message != null) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  message!,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
              if (details.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.lg),
                AppCard(child: Column(children: details)),
              ],
              const SizedBox(height: AppSpacing.lg),
              AppButton(label: primaryLabel, onPressed: onPrimary, size: AppButtonSize.lg, expanded: true),
              if (secondaryLabel != null) ...[
                const SizedBox(height: AppSpacing.xs),
                AppButton(
                  label: secondaryLabel!,
                  variant: AppButtonVariant.ghost,
                  onPressed: onSecondary,
                  expanded: true,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
