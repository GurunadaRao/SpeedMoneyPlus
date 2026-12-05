import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';

enum AppStateKind {
  empty,
  noResults,
  error,
  offline,
  notFound,
  emptyDocuments,
  confirmed,
}

const _stateAssets = <AppStateKind, String>{
  AppStateKind.empty: 'assets/images/states/state_empty.png',
  AppStateKind.noResults: 'assets/images/states/state_no_results.png',
  AppStateKind.error: 'assets/images/states/state_error.png',
  AppStateKind.offline: 'assets/images/states/state_offline.png',
  AppStateKind.notFound: 'assets/images/states/state_404.png',
  AppStateKind.emptyDocuments: 'assets/images/states/state_empty_docs.png',
  AppStateKind.confirmed: 'assets/images/states/state_success.png',
};

/// Pre-warms core state PNGs in Flutter's [ImageCache] for zero-latency rendering.
Future<void> precacheStateIllustrations(BuildContext context) async {
  for (final path in _stateAssets.values) {
    if (!context.mounted) return;
    await precacheImage(AssetImage(path), context).catchError((_) {});
  }
}

/// Low-latency, zero-highlight illustrated state view for the Agent app.
class AppStateView extends StatelessWidget {
  const AppStateView({
    super.key,
    required this.kind,
    required this.message,
    this.title,
    this.fallbackIcon,
    this.action,
    this.compact = false,
  });

  final AppStateKind kind;
  final String? title;
  final String message;
  final IconData? fallbackIcon;
  final Widget? action;
  final bool compact;

  IconData get _defaultIcon => switch (kind) {
        AppStateKind.offline => Icons.wifi_off_outlined,
        AppStateKind.error => Icons.error_outline,
        AppStateKind.notFound => Icons.find_in_page_outlined,
        AppStateKind.emptyDocuments => Icons.description_outlined,
        AppStateKind.confirmed => Icons.check_circle_outline,
        AppStateKind.noResults => Icons.search_off_outlined,
        AppStateKind.empty => Icons.inbox_outlined,
      };

  @override
  Widget build(BuildContext context) {
    final imgHeight = compact ? 96.0 : 132.0;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cachePx = (imgHeight * dpr).round().clamp(96, 512);
    final t = Theme.of(context).textTheme;

    return Padding(
      padding: EdgeInsets.symmetric(vertical: compact ? 16 : 32, horizontal: 24),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeFocus(
              child: RepaintBoundary(
                child: SizedBox(
                  height: imgHeight,
                  child: Image.asset(
                    _stateAssets[kind]!,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    filterQuality: FilterQuality.medium,
                    cacheWidth: cachePx,
                    errorBuilder: (_, _, _) => Icon(
                      fallbackIcon ?? _defaultIcon,
                      size: 40,
                      color: kind == AppStateKind.error ? AppColors.error : AppColors.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
            if (title != null) ...[
              const SizedBox(height: 14),
              Text(title!, textAlign: TextAlign.center, style: t.titleMedium),
            ],
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: t.bodyLarge?.copyWith(color: AppColors.textSecondary),
            ),
            if (action != null) ...[
              const SizedBox(height: 14),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}
